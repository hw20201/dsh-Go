import 'package:dsh_app/state/hosts_state.dart';

/// An [activeHostProvider] pinned to [host].
class FixedActiveHost extends ActiveHostController {
  FixedActiveHost(this.host);

  final HostRef host;

  @override
  HostRef build() => host;
}

/// A loaded, empty host list.
class FixedHosts extends HostsController {
  @override
  HostsState build() => const HostsState(loaded: true);
}
