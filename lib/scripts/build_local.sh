#!/usr/bin/env bash
# 一键构建 release arm64-v8a APK（本机 Linux/IDX 环境）。
#
# 只需准备：
#   1. 签名密钥 android/app/key.jks
#   2. ~/.bashrc 中导出的密码：
#        export PILI_STORE_PASSWORD='...'
#        export PILI_KEY_PASSWORD='...'    # 省略则与 store 密码相同
#        export PILI_KEY_ALIAS='...'       # 省略则自动从 keystore 读取唯一 alias
#
# 用法： bash lib/scripts/build_local.sh
#
# 脚本会自动完成：加载密码 → 准备 JDK 17 / fvm Flutter / Android NDK 与 SDK 平台
# → 磁盘空间不足时清理缓存 → 打 Flutter SDK 补丁 → 构建并校验签名。
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
workspace="$(cd -- "$script_dir/../.." && pwd)"
cd "$workspace"

# home 分区很小，体积大的内容（构建产物、额外 SDK 组件）放到 /tmp。
EXTRA_SDK_DIR="${PILI_EXTRA_SDK_DIR:-/tmp/android-extra}"
BUILD_DIR="${PILI_BUILD_DIR:-/tmp/pili-build}"
MIN_FREE_MB=1500

log() { printf '\n==> %s\n' "$*"; }
die() { printf '错误：%s\n' "$*" >&2; exit 1; }
free_mb() { df -Pm "$1" | awk 'NR==2 {print $4}'; }

# ---------------------------------------------------------------- 密码
log "加载签名密码"
if [[ -z "${PILI_STORE_PASSWORD:-}" && -f ~/.bashrc ]]; then
  # ~/.bashrc 在非交互 shell 中会提前 return，所以 source 之后仍为空时，
  # 只提取其中的 export PILI_* 行。
  set +eu
  # shellcheck disable=SC1090
  source ~/.bashrc >/dev/null 2>&1
  set -eu
  if [[ -z "${PILI_STORE_PASSWORD:-}" ]]; then
    eval "$(grep -E '^[[:space:]]*export[[:space:]]+PILI_[A-Z_]+=' ~/.bashrc)"
  fi
fi
[[ -n "${PILI_STORE_PASSWORD:-}" ]] || die "未设置 PILI_STORE_PASSWORD（请写入 ~/.bashrc）"
key_password="${PILI_KEY_PASSWORD:-$PILI_STORE_PASSWORD}"

keystore="android/app/key.jks"
[[ -f "$keystore" ]] || die "找不到 $keystore"

# ---------------------------------------------------------------- JDK 17
# 项目 Gradle/AGP 配置以 17 为目标，系统默认的 21 会导致 Kotlin jvmTarget 不一致。
log "准备 JDK 17"
java_home="${JAVA_HOME_17:-}"
if [[ -z "$java_home" ]]; then
  # 多个 nix JDK 17 时取版本号最高的那个。
  java_home="$(ls -d /nix/store/*-openjdk-17.* 2>/dev/null \
    | sed -E 's/^(.*-openjdk-(17[^/]*))$/\2 \1/' | sort -V | awk '{print $2}' \
    | while read -r d; do [[ -x "$d/bin/javac" ]] && echo "$d"; done | tail -1)"
fi
[[ -n "$java_home" && -x "$java_home/bin/java" ]] || die "找不到 JDK 17，请设置 JAVA_HOME_17"
export JAVA_HOME="$java_home"
export PATH="$JAVA_HOME/bin:$PATH"
echo "JAVA_HOME=$JAVA_HOME"

# ---------------------------------------------------------------- Flutter（fvm）
log "准备 fvm Flutter"
command -v git >/dev/null 2>&1 || die "PATH 中找不到 git（Flutter 需要）"
flutter_version="$(sed -nE 's/.*"flutter"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' .fvmrc)"
[[ -n "$flutter_version" ]] || die ".fvmrc 中找不到 flutter 版本"
fvm_sdk="$HOME/fvm/versions/$flutter_version"
flutter_sdk="$workspace/.fvm/flutter_sdk"
if [[ ! -x "$fvm_sdk/bin/flutter" ]]; then
  # 本机尚未安装该版本时交给 fvm 下载（fvm 位于 ~/.pub-cache/bin）。
  command -v fvm >/dev/null 2>&1 || export PATH="$HOME/.pub-cache/bin:$PATH"
  command -v fvm >/dev/null 2>&1 || die "未安装 fvm"
  fvm install "$flutter_version"
fi
if [[ "$(readlink -f "$flutter_sdk" 2>/dev/null)" != "$(readlink -f "$fvm_sdk")" ]]; then
  mkdir -p .fvm
  ln -sfn "$fvm_sdk" "$flutter_sdk"
fi
# 直接把锁定版本的 bin 放到 PATH 前面，flutter/dart 都指向 .fvmrc 指定的版本。
export PATH="$flutter_sdk/bin:$PATH"
flutter --version | sed -n 1p

# ---------------------------------------------------------------- 磁盘空间
log "检查磁盘空间"
# 构建目录放到 /tmp，避免撑满 home。
if [[ ! -L build ]]; then
  rm -rf build
  mkdir -p "$BUILD_DIR"
  ln -sfn "$BUILD_DIR" build
fi
mkdir -p "$BUILD_DIR"
if (( $(free_mb "$HOME") < MIN_FREE_MB )); then
  echo "home 可用空间不足 ${MIN_FREE_MB}MB，清理可再生的缓存..."
  rm -rf ~/.dartServer ~/.npm/_cacache ~/.npm/_logs ~/.cache/* "$BUILD_DIR"/*
  find ~/.gradle/daemon -name '*.log' -delete 2>/dev/null || true
fi
echo "home 可用 $(free_mb "$HOME")MB，/tmp 可用 $(free_mb /tmp)MB"

# ---------------------------------------------------------------- Android SDK
log "准备 Android SDK 组件"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$HOME/.androidsdkroot}"
export ANDROID_HOME="$ANDROID_SDK_ROOT"
[[ -d "$ANDROID_SDK_ROOT" ]] || die "找不到 Android SDK：$ANDROID_SDK_ROOT"

ndk_version="$(sed -nE 's/.*val ndkVersion: String = "([^"]+)".*/\1/p' \
  "$flutter_sdk/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt")"
compile_sdk="$(sed -nE 's/^[[:space:]]*compileSdk = ([0-9]+).*/\1/p' android/app/build.gradle.kts)"
[[ -n "$ndk_version" && -n "$compile_sdk" ]] || die "无法解析所需的 NDK / compileSdk 版本"

# SDK 根目录多为只读的 nix 软链，缺的组件装到 /tmp 再软链进去。
ensure_sdk_pkg() {
  local pkg="$1" rel="$2"
  [[ -e "$ANDROID_SDK_ROOT/$rel" ]] && { echo "已存在：$pkg"; return; }
  if [[ ! -e "$EXTRA_SDK_DIR/$rel" ]]; then
    echo "安装：$pkg"
    mkdir -p "$EXTRA_SDK_DIR"
    cp -r "$ANDROID_SDK_ROOT/licenses" "$EXTRA_SDK_DIR/" 2>/dev/null || true
    yes | sdkmanager --sdk_root="$EXTRA_SDK_DIR" "$pkg" >/dev/null
  fi
  mkdir -p "$(dirname "$ANDROID_SDK_ROOT/$rel")"
  ln -sfn "$EXTRA_SDK_DIR/$rel" "$ANDROID_SDK_ROOT/$rel"
  echo "已链接：$pkg"
}
ensure_sdk_pkg "ndk;$ndk_version" "ndk/$ndk_version"
if [[ ! -e "$ANDROID_SDK_ROOT/platforms/android-$compile_sdk" ]]; then
  ensure_sdk_pkg "platforms;android-$compile_sdk.0" "platforms/android-$compile_sdk.0"
fi

# ---------------------------------------------------------------- 签名
log "写入签名配置"
# alias 未显式给出时从 keystore 读取；仅在恰好只有一个条目时才自动采用。
alias="${PILI_KEY_ALIAS:-}"
if [[ -z "$alias" ]]; then
  mapfile -t aliases < <(
    keytool -list -keystore "$keystore" -storepass "$PILI_STORE_PASSWORD" 2>/dev/null \
      | sed -nE '/, (PrivateKeyEntry|trustedCertEntry)/ s/^([^,]+),.*/\1/p'
  )
  if [[ ${#aliases[@]} -ne 1 ]]; then
    printf '  %s\n' "${aliases[@]}" >&2
    die "keystore 中有 ${#aliases[@]} 个 alias，请用 PILI_KEY_ALIAS 指定"
  fi
  alias="${aliases[0]}"
fi
keytool -list -keystore "$keystore" -storepass "$PILI_STORE_PASSWORD" -alias "$alias" \
  >/dev/null 2>&1 || die "keystore 密码或 alias（$alias）不正确"

# key.properties 已被 android/.gitignore 忽略；密码只在本地落盘，不进仓库。
(
  umask 077
  cat > android/key.properties <<EOF
storeFile=key.jks
storePassword=$PILI_STORE_PASSWORD
keyAlias=$alias
keyPassword=$key_password
EOF
)
echo "已写入 android/key.properties（alias=$alias）"

# ---------------------------------------------------------------- 构建
# build.sh 会把动态版本号写进 pubspec.yaml，构建结束后还原，避免误提交。
cp pubspec.yaml "$BUILD_DIR/pubspec.yaml.bak"
trap 'cp "$BUILD_DIR/pubspec.yaml.bak" pubspec.yaml' EXIT

log "生成版本信息"
bash lib/scripts/build.sh android

log "Flutter SDK 打补丁"
dart run lib/scripts/pre_build.dart apply-patches --platform android --ci

log "构建 APK"
flutter build apk \
  --release \
  --split-per-abi \
  --target-platform android-arm64 \
  --dart-define-from-file=pili_release.json

# ---------------------------------------------------------------- 产物
apk="build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
[[ -f "$apk" ]] || die "未找到产物 $apk"
version_name="$(sed -nE 's/.*"pili.name":"([^"]+)".*/\1/p' pili_release.json)"
out="build/PiliPlus_android_${version_name}_arm64-v8a.apk"
cp "$apk" "$out"

apksigner="$(ls -d "$ANDROID_SDK_ROOT"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1)"
if [[ -n "$apksigner" ]]; then
  "$apksigner" verify --print-certs "$out" | grep 'SHA-256' || die "APK 签名校验失败"
fi

# 中间产物体积大且可再生，构建完删除以释放 /tmp。
rm -rf "$BUILD_DIR/app/intermediates" "$BUILD_DIR/app/tmp"

log "完成"
ls -la "$out"
echo "绝对路径：$(readlink -f "$out")"
