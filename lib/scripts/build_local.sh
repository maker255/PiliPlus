#!/usr/bin/env bash
# 本地构建 release arm64-v8a APK。
#
# 前置：把签名密钥放到 android/app/key.jks，并导出密码环境变量：
#   export PILI_STORE_PASSWORD='...'
#   export PILI_KEY_PASSWORD='...'        # 与 store 密码相同时可省略
#   export PILI_KEY_ALIAS='...'           # 省略则自动从 keystore 读取唯一 alias
#
# 用法： lib/scripts/build_local.sh
set -euo pipefail

# 固定使用 JDK 17：项目 Gradle/AGP 配置以 17 为目标，系统默认的 21 会导致
# Kotlin jvmTarget 与 toolchain 不一致。
export JAVA_HOME="${JAVA_HOME_17:-/nix/store/j29aw4vdyzglbwbx7gv3bb4nn6zxwwls-openjdk-17.0.17+10}"
export PATH="$JAVA_HOME/bin:$PATH"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$HOME/.androidsdkroot}"
export ANDROID_HOME="$ANDROID_SDK_ROOT"

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
workspace="$(cd -- "$script_dir/../.." && pwd)"
cd "$workspace"

# fvm 自身的启动脚本需要 PATH 上已有 dart，而本机没有全局 Dart/Flutter，
# 只有 fvm 按 .fvmrc 装好的那份 SDK。把它的 bin 直接放到 PATH 前面，
# flutter/dart 就都指向项目锁定的版本，无需再经过 fvm 转发。
flutter_sdk="$workspace/.fvm/flutter_sdk"
if [[ -x "$flutter_sdk/bin/flutter" ]]; then
  export PATH="$flutter_sdk/bin:$PATH"
elif ! command -v flutter >/dev/null 2>&1; then
  echo "错误：找不到项目锁定的 Flutter SDK（$flutter_sdk）。" >&2
  echo "请先执行 'fvm install' 生成 .fvm/flutter_sdk 软链。" >&2
  exit 1
fi

keystore="android/app/key.jks"
if [[ ! -f "$keystore" ]]; then
  echo "错误：找不到 $keystore" >&2
  exit 1
fi
if [[ -z "${PILI_STORE_PASSWORD:-}" ]]; then
  echo "错误：未设置 PILI_STORE_PASSWORD" >&2
  exit 1
fi
key_password="${PILI_KEY_PASSWORD:-$PILI_STORE_PASSWORD}"

# alias 未显式给出时从 keystore 读取；仅在恰好只有一个条目时才自动采用。
alias="${PILI_KEY_ALIAS:-}"
if [[ -z "$alias" ]]; then
  mapfile -t aliases < <(
    keytool -list -keystore "$keystore" -storepass "$PILI_STORE_PASSWORD" 2>/dev/null \
      | sed -nE '/, (PrivateKeyEntry|trustedCertEntry)/ s/^([^,]+),.*/\1/p'
  )
  if [[ ${#aliases[@]} -ne 1 ]]; then
    echo "错误：keystore 中有 ${#aliases[@]} 个 alias，请用 PILI_KEY_ALIAS 指定。" >&2
    printf '  %s\n' "${aliases[@]}" >&2
    exit 1
  fi
  alias="${aliases[0]}"
fi

# key.properties 已被 android/.gitignore 忽略；密码只在本地落盘，不进仓库。
umask 077
cat > android/key.properties <<EOF
storeFile=key.jks
storePassword=$PILI_STORE_PASSWORD
keyAlias=$alias
keyPassword=$key_password
EOF
echo "已写入 android/key.properties（alias=$alias）"

# 生成 pili_release.json 与版本号，逻辑与 CI 的 gen-build-info 一致。
bash lib/scripts/build.sh android

# 把 Flutter SDK 补丁打到 fvm 管理的这份 SDK 上。--ci 跳过交互确认。
dart run lib/scripts/pre_build.dart apply-patches --platform android --ci

flutter build apk \
  --release \
  --target-platform android-arm64 \
  --dart-define-from-file=pili_release.json

echo
echo "产物："
ls -la build/app/outputs/flutter-apk/*.apk
