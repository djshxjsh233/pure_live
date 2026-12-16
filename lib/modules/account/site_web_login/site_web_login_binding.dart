import 'package:pure_live/common/index.dart';
import 'package:pure_live/modules/account/site_web_login/site_web_login_config.dart';
import 'package:pure_live/modules/account/site_web_login/site_web_login_controller.dart';

class SiteWebLoginBinding extends Binding {
  SiteWebLoginBinding(this.siteId);

  final String siteId;

  @override
  List<Bind> dependencies() {
    return [Bind.lazyPut(() => SiteWebLoginController(siteWebLoginConfigFor(siteId)))];
  }
}
