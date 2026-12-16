/// 路由路径
class RoutePath {
  /// 首页
  static const kInitial = "/home";

  /// 关注
  static const kFavorite = "/favorite";

  /// 关注
  static const kFavoriteAreas = "/favoriteAreas";

  /// 热门
  static const kPopular = "/popular";

  /// 分类
  static const kAreas = "/areas";

  /// 分类房间
  static const kAreaRooms = "/area_rooms";

  /// 分类房间（多级目录下钻）路由名前缀，每级拼上分区 id 以保证可叠加
  static const kAreaSubRoomsPrefix = "/area_sub_rooms";

  /// 播放页面
  static const kLivePlay = "/live_play";

  /// 多画面同看页面
  static const kMultiview = "/multiview";

  /// 搜索
  static const kSearch = "/search";

  /// 设置
  static const kSettings = "/settings";

  /// 本地恢复
  static const kBackup = "/backup";
  static const kRemoteSync = "/remote_sync";

  /// Gist 云备份
  static const kGistBackup = "/gist_backup";

  /// 关于
  static const kAbout = "/about";

  /// 版本历史记录

  /// 历史记录
  static const kHistory = "/history";

  /// 捐赠
  static const kDonate = "/donate";

  /// 我的
  static const kMine = "/mine";

  /// 登陆
  static const kSignIn = "/sign_in";

  /// 登陆
  static const kUserManage = "/user_manage";

  /// 登陆
  static const kUpdatePassword = "/update_password";

  /// 弹幕过滤

  static const kSettingsDanmuShield = "/shield";

  static const kSettingsHotAreas = "/hot_areas";

  /// kBiliBiliQRLogin
  static const kSettingsAccount = "/settings_account";

  static const kBiliBiliQRLogin = "/bilibili_qr_login";

  static const kBiliBiliWebLogin = "/bilibili_web_login";

  /// webview
  static const kWebview = "/webview_all";

  /// kToolbox
  static const kToolbox = "/tool_box";

  static const kHuyaCookie = "/huya_cookie";

  static const kDouyuAccountCookie = "/douyu_account_cookie";

  static const kDouyinCookie = "/douyin_cookie";

  // WebDavPage
  static const kWebDavPage = "/web_dav_page";

  /// Historical alias that opened the Douyin cookie page in older releases.
  static const kDouyuCookie = "/douyu_cookie";

  static const kKuaishouCookie = "/kuaishou_cookie";

  /// Official web login (WebView) per site; the manual cookie pages above
  /// stay registered as the paste fallback.
  static const kDouyinWebLogin = "/douyin_web_login";

  static const kKuaishouWebLogin = "/kuaishou_web_login";

  static const kDouyuWebLogin = "/douyu_web_login";

  static const kHuyaWebLogin = "/huya_web_login";

  static const kWebSearch = "/web_search";

  static const kSettingsTags = '/settingTags';
}
