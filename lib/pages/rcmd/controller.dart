import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/utils/storage_pref.dart';

class RcmdController extends CommonListController {
  late bool enableSaveLastData = Pref.enableSaveLastData;

  /// 可在设置页切换后立即生效，无需重启
  RcmdSource rcmdSource = Pref.rcmdSource;
  final bool appRcmd = Pref.appRcmd;

  int? lastRefreshAt;
  late bool savedRcmdTip = Pref.savedRcmdTip;

  bool _isRefresh = true;
  bool _isColdStart = true;
  int _appMaxIdx = 0;
  int _appMinIdx = 0;
  int _desktopFreshIdx = 0;

  @override
  bool get isEnd => false;

  @override
  void onInit() {
    super.onInit();
    page = 0;
    queryData();
  }

  @override
  Future<void> queryData([bool isRefresh = true]) {
    if (isLoading || (!isRefresh && isEnd)) return Future.value();
    _isRefresh = isRefresh;
    return super.queryData(isRefresh);
  }

  void _onAppIdxUpdate(int maxIdx, int minIdx) {
    _isColdStart = false;
    if (_appMaxIdx == 0 || maxIdx > _appMaxIdx) {
      _appMaxIdx = maxIdx;
    }

    if (_appMinIdx == 0 ||
        (!enableSaveLastData && _isRefresh) ||
        minIdx < _appMinIdx) {
      _appMinIdx = minIdx;
    }
  }

  @override
  Future<LoadingState> customGetData() {
    return switch (rcmdSource) {
      RcmdSource.app => VideoHttp.rcmdVideoListApp(
        idx: _isColdStart ? 0 : (_isRefresh ? _appMaxIdx : _appMinIdx),
        pull: _isRefresh,
        isColdStart: _isColdStart,
        onIdxUpdate: _onAppIdxUpdate,
      ),
      // 桌面端：与官方 Windows 客户端一致，每次请求 30 条
      RcmdSource.desktop => VideoHttp.rcmdVideoList(
        freshIdx: _desktopFreshIdx,
        ps: 30,
        desktop: true,
        freshType: _isColdStart ? 0 : (_isRefresh ? 3 : 4),
      ),
      RcmdSource.web => VideoHttp.rcmdVideoList(freshIdx: page, ps: 20),
    };
  }

  @override
  bool handleError(String? errMsg) {
    return enableSaveLastData;
  }

  @override
  void handleListResponse(List dataList) {
    if (rcmdSource == RcmdSource.desktop) {
      _isColdStart = false;
      _desktopFreshIdx++;
    }

    if (enableSaveLastData && page == 0) {
      if (loadingState.value case Success(:final response)) {
        if (response != null && response.isNotEmpty) {
          if (savedRcmdTip) {
            lastRefreshAt = dataList.length;
          }
          if (response.length > 200) {
            dataList.addAll(response.take(50));
          } else {
            dataList.addAll(response);
          }
        }
      }
    }
  }

  @override
  Future<void> onRefresh() {
    page = 0;
    isEnd = false;
    return queryData();
  }

  @override
  Future<void> onReload() {
    _isColdStart = true;
    _appMaxIdx = 0;
    _appMinIdx = 0;
    _desktopFreshIdx = 0;
    return super.onReload();
  }

  void toTopAndRefresh() {
    scrollController.jumpToTop();
    showRefresh();
  }
}
