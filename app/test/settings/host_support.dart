import 'package:dsh_app/state/hosts_state.dart';

class FixedActiveHost extends ActiveHostController {
  FixedActiveHost(this.host);
  final HostRef host;
  @override
  HostRef build() => host;
  @override
  Future<void> get ready async {}
}

class FixedHosts extends HostsController {
  @override
  HostsState build() => const HostsState(loaded: true);
  @override
  Future<void> get ready async {}
}
