// Subagents and agent teams of the active host, the native implementation of
// the subagent and Agent Teams panels.
// See packages/dsh_client/lib/src/agents_api.dart for the wire side.
//
// The lineage is built from the session list the app already keeps
// (`session/list` lists subagent children with their parent and carries the
// `subagentCatalog`, `subagentTiming` and `subagent` projection hints), so the
// chat header can show it without extra requests. The team panel reads the
// Lead's `agentTeam` projection live (`session/projections` +
// `session/control`) and the messages members received.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'connection_state.dart';
import 'plugins_state.dart';
import 'sessions_state.dart';

/// Every session of the active host by id, subagent children included.
final hostSessionsProvider = Provider<Map<String, SessionSummary>>((ref) {
  if (ref.watch(activeConnectionProvider).value == null) return const {};
  ref.watch(sessionsProvider);
  final all = ref.read(sessionsProvider.notifier).allSessions;
  return {for (final s in all) s.sessionId: s};
});

/// What a subagent is doing, as the chip says it.
enum AgentRunState {
  running,
  completed,
  failed,
  idle;

  String get label => switch (this) {
    running => appL10n.commonRunning,
    completed => appL10n.commonCompleted,
    failed => appL10n.stateAgentError,
    idle => appL10n.stateNotRunning,
  };
}

String subagentModeLabel(SubagentMode mode) => switch (mode) {
  SubagentMode.oneShot => appL10n.stateAgentOneShot,
  SubagentMode.continuable => appL10n.stateAgentContinuable,
  SubagentMode.external => appL10n.stateAgentExternal,
  SubagentMode.unknown => appL10n.stateSubagent,
};

/// One child in a lineage tree.
class SubagentNode {
  const SubagentNode({
    required this.id,
    required this.parentId,
    required this.label,
    required this.mode,
    required this.state,
    this.title,
    this.timing,
    this.createdAt,
    this.name,
    this.children = const [],
  });

  final String id;
  final String parentId;

  /// The creation label (the task the parent gave it), else its title.
  final String label;
  final SubagentMode mode;
  final AgentRunState state;

  /// The child's own session title, when it differs from [label].
  final String? title;
  final SubagentTiming? timing;
  final DateTime? createdAt;

  /// Full tree name, absent when this child or any ancestor has no name.
  final String? name;
  final List<SubagentNode> children;

  /// External tasks have no local conversation.
  bool get openable => mode != SubagentMode.external;
  bool get running => state == AgentRunState.running;

  SubagentAddress get address => SubagentAddress(parentSessionId: parentId, childSessionId: id, mode: mode);

  /// This node and every descendant, depth first.
  Iterable<SubagentNode> get flattened sync* {
    yield this;
    for (final child in children) {
      yield* child.flattened;
    }
  }
}

AgentRunState _stateOf(SessionSummary? summary) {
  if (summary == null) return AgentRunState.idle;
  if (summary.running) return AgentRunState.running;
  return switch (summary.projections.subagentTiming?.lastTurnCompleted) {
    true => AgentRunState.completed,
    false => AgentRunState.failed,
    null => AgentRunState.idle,
  };
}

/// The direct children of [parentId] (and theirs, recursively): the parent's
/// catalog first, in creation order, then listed children the catalog does
/// not name yet.
List<SubagentNode> buildLineage(
  String parentId,
  Map<String, SessionSummary> sessions, {
  int depth = 0,
  Set<String>? seen,
}) {
  // Build once per snapshot traversal; even a leaf used to scan every host
  // session again. Keep this local so deletion/reparenting needs no cache invalidation.
  final childrenByParent = <String, List<SessionSummary>>{};
  for (final session in sessions.values) {
    final parent = session.parentSessionId;
    if (session.isSubagent && parent != null) {
      (childrenByParent[parent] ??= []).add(session);
    }
  }
  return _buildLineage(parentId, sessions, childrenByParent, depth, seen ?? <String>{parentId}, '');
}

List<SubagentNode> _buildLineage(
  String parentId,
  Map<String, SessionSummary> sessions,
  Map<String, List<SessionSummary>> childrenByParent,
  int depth,
  Set<String> visited,
  String? parentName,
) {
  final parent = sessions[parentId];
  final entries = <SubagentCatalogEntry>[...?parent?.projections.subagentCatalog];
  final named = {for (final e in entries) e.id};
  final extra = [
    for (final s in childrenByParent[parentId] ?? const <SessionSummary>[])
      if (!named.contains(s.sessionId)) s,
  ]..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
  for (final s in extra) {
    final identity = s.projections.subagentIdentity;
    entries.add(
      SubagentCatalogEntry(id: s.sessionId, mode: identity?.mode ?? SubagentMode.unknown, label: identity?.label),
    );
  }
  final nodes = <SubagentNode>[];
  for (final entry in entries) {
    final summary = sessions[entry.id];
    // The durable catalog can outlive a removed/reparented Session. A listed
    // Session with an explicit owner must still belong to this direct parent.
    if (summary != null && (!summary.isSubagent || summary.parentSessionId != parentId)) continue;
    if (!visited.add(entry.id)) continue;
    final identity = summary?.projections.subagentIdentity;
    final title = summary?.title?.trim();
    final label = entry.label ?? identity?.label ?? title;
    final mode = entry.mode == SubagentMode.unknown && identity != null ? identity.mode : entry.mode;
    final name = parentName == null || entry.name == null
        ? null
        : parentName.isEmpty
        ? entry.name
        : '$parentName/${entry.name}';
    nodes.add(
      SubagentNode(
        id: entry.id,
        parentId: parentId,
        label: label == null || label.isEmpty ? appL10n.stateSubagent : label,
        mode: mode,
        state: mode == SubagentMode.external ? AgentRunState.idle : _stateOf(summary),
        title: title == null || title.isEmpty || title == label ? null : title,
        timing: summary?.projections.subagentTiming,
        createdAt: entry.createdAt,
        name: name,
        children: mode == SubagentMode.external
            ? const []
            : _buildLineage(entry.id, sessions, childrenByParent, depth + 1, visited, name),
      ),
    );
  }
  return nodes;
}

/// The lineage under one conversation.
final subagentLineageProvider = Provider.autoDispose.family<List<SubagentNode>, String>((ref, parentId) {
  final sessions = ref.watch(hostSessionsProvider);
  return buildLineage(parentId, sessions);
});

/// A child conversation's place under its parent.
class SubagentParent {
  const SubagentParent({required this.address, required this.label, required this.parentTitle});

  final SubagentAddress address;

  /// The child's creation label (header title).
  final String label;
  final String parentTitle;
}

/// Where [sessionId] sits when it is a subagent child; null for a root
/// conversation (or one the session list doesn't know yet).
final subagentParentProvider = Provider.autoDispose.family<SubagentParent?, String>((ref, sessionId) {
  final sessions = ref.watch(hostSessionsProvider);
  final self = sessions[sessionId];
  final parentId = self?.parentSessionId;
  if (self == null || !self.isSubagent || parentId == null) return null;
  final parent = sessions[parentId];
  SubagentCatalogEntry? entry;
  for (final e in parent?.projections.subagentCatalog ?? const []) {
    if (e.id == sessionId) entry = e;
  }
  final identity = self.projections.subagentIdentity;
  final label = entry?.label ?? identity?.label ?? self.title?.trim();
  final parentTitle = parent?.title?.trim();
  return SubagentParent(
    address: SubagentAddress(
      parentSessionId: parentId,
      childSessionId: sessionId,
      mode: entry?.mode ?? identity?.mode ?? SubagentMode.unknown,
    ),
    label: label == null || label.isEmpty ? appL10n.stateSubagent : label,
    parentTitle: parentTitle == null || parentTitle.isEmpty ? appL10n.stateParentChat : parentTitle,
  );
});

/// The root of the durable subagent tree; ordinary Session forks start a new tree.
String teamLeadId(String sessionId, Map<String, SessionSummary> sessions) {
  var id = sessionId;
  final seen = <String>{id};
  while (true) {
    final session = sessions[id];
    if (session == null) break;
    final parent = session.parentSessionId;
    if (!session.isSubagent || parent == null || !seen.add(parent)) break;
    id = parent;
  }
  return id;
}

/// What the chat header shows for the current conversation.
class HeaderAgents {
  const HeaderAgents({this.parent, this.children = 0, this.running = 0, this.team, this.leadId, this.teammates = 0});

  /// Set in a subagent conversation: the breadcrumb back.
  final SubagentParent? parent;

  /// Direct children and how many of them run.
  final int children;
  final int running;

  /// The Lead's team when the Agent Teams bundle is on.
  final TeamSnapshot? team;
  final String? leadId;
  final int teammates;

  bool get isChild => parent != null;
  bool get hasTeam => team != null && leadId != null;
  bool get isEmpty => !isChild && children == 0 && !hasTeam;

  @override
  bool operator ==(Object other) =>
      other is HeaderAgents &&
      other.parent?.address == parent?.address &&
      other.parent?.label == parent?.label &&
      other.parent?.parentTitle == parent?.parentTitle &&
      other.children == children &&
      other.running == running &&
      other.leadId == leadId &&
      other.teammates == teammates &&
      (other.team == null) == (team == null);

  @override
  int get hashCode => Object.hash(
    parent?.address,
    parent?.label,
    parent?.parentTitle,
    children,
    running,
    leadId,
    teammates,
    team == null,
  );
}

final headerAgentsProvider = Provider.autoDispose.family<HeaderAgents, String>((ref, sessionId) {
  final sessions = ref.watch(hostSessionsProvider);
  if (sessions.isEmpty) return const HeaderAgents();
  final parent = ref.watch(subagentParentProvider(sessionId));
  final children = ref.watch(subagentLineageProvider(sessionId));
  final leadId = teamLeadId(sessionId, sessions);
  final snapshot = sessions[leadId]?.projections.agentTeam;
  final team = snapshot != null && (snapshot.enabled || snapshot.tasks.isNotEmpty) ? snapshot : null;
  final members = team == null ? const <TeamMemberView>[] : teamMembers(team, sessions, leadId: leadId);
  return HeaderAgents(
    parent: parent,
    children: children.length,
    running: team == null
        ? children.where((c) => c.running).length
        : members.where((m) => !m.member.lead && m.running).length,
    team: team,
    leadId: team == null ? null : leadId,
    teammates: members.where((m) => !m.member.lead).length,
  );
});

// -----------------------------------------------------------------------------
// Agent team

/// The Agent Teams bundle (Team service, tools and the official panel).
const agentTeamBundle = '@deepseek-ai/dsh-experimental-agent-team-profile';

/// The bundle row on the active host; null while unknown or not offered.
final agentTeamBundleProvider = Provider<AsyncValue<PluginBundle?>>((ref) {
  return ref
      .watch(installedPluginsProvider)
      .whenData((bundles) => bundles?.where((b) => b.name == agentTeamBundle).firstOrNull);
});

/// Live `agentTeam` of one Lead: the list hint at once, then
/// `session/projections`, then `session/control` frames. Null data means the
/// Team projection is absent (bundle off).
class TeamController extends Notifier<AsyncValue<TeamSnapshot?>> {
  TeamController(this.leadId);

  final String leadId;

  /// Seq of the team shown (-1: none yet): an older seed or frame never
  /// replaces a newer one.
  int _seq = -1;

  int _seedTicket = 0;
  bool _hasControlCut = false;

  @override
  AsyncValue<TeamSnapshot?> build() {
    _seq = -1;
    _hasControlCut = false;
    final conn = ref.watch(activeConnectionProvider).value;
    // Re-read after the bundle switches (late enabling registers the
    // projection on the open Lead).
    ref.watch(agentTeamBundleProvider.select((b) => b.value?.enabled ?? false));
    if (conn == null) return const AsyncData(null);
    final hint = ref.read(hostSessionsProvider)[leadId]?.projections.agentTeam;
    final sub = conn.client.watchSessionControl().listen(
      (update) => _onControl(update, conn.client),
      onError: (Object _) {},
    );
    ref.onDispose(() => unawaited(sub.cancel()));
    unawaited(_seed(conn.client, retainOnError: hint != null));
    return hint == null ? const AsyncLoading() : AsyncData(hint);
  }

  Future<void> _seed(DshClient client, {required bool retainOnError}) async {
    // Notifier.ref changes when dependencies rebuild; this read belongs to this build.
    final r = ref;
    final ticket = ++_seedTicket;
    final readyGeneration = client.mux.lastReadyGenerationNumber;
    try {
      final projections = await client.projections(leadId);
      if (!r.mounted || ticket != _seedTicket || client.mux.lastReadyGenerationNumber != readyGeneration) {
        return;
      }
      if (_seq >= 0 && (projections == null || projections.asOfSeq <= _seq)) return;
      if (projections != null) _seq = projections.asOfSeq;
      state = AsyncData(projections?.agentTeam);
    } catch (error, stack) {
      if (!r.mounted || ticket != _seedTicket || client.mux.lastReadyGenerationNumber != readyGeneration) {
        return;
      }
      if (!retainOnError && _seq < 0) state = AsyncError(error, stack);
    }
  }

  void _onControl(SessionControlUpdate update, DshClient client) {
    if (!ref.mounted) return;
    switch (update) {
      case SessionControlBaseline(:final projections):
        if (_hasControlCut) ++_seedTicket;
        _hasControlCut = true;
        final mine = projections[leadId];
        if (mine != null && mine.has('agentTeam')) {
          _seq = mine.asOfSeq;
          state = AsyncData(mine.agentTeam);
        } else if (mine == null) {
          // Cold sessions are absent from the resident baseline. Their
          // current query can replace the cache, but a failed query cannot.
          _seq = -1;
          unawaited(_seed(client, retainOnError: state.hasValue));
        }
      case SessionControlProjection(:final sessionId, :final key, :final value, :final seq)
          when sessionId == leadId && key == 'agentTeam':
        if (seq <= _seq) return;
        _seq = seq;
        state = AsyncData(TeamSnapshot.fromJson(value));
      default:
        break;
    }
  }

  /// Re-reads the projection (pull to refresh, after enabling the bundle).
  Future<void> refresh() async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client != null) await _seed(client, retainOnError: state.hasValue);
  }
}

final teamProvider = NotifierProvider.autoDispose.family<TeamController, AsyncValue<TeamSnapshot?>, String>(
  TeamController.new,
);

/// A roster row with its live activity and exact browsing route.
class TeamMemberView {
  const TeamMemberView({
    required this.member,
    required this.running,
    this.model,
    this.mode = SubagentMode.continuable,
    this.address,
    this.label,
    this.runState,
  });

  final TeamMember member;
  final bool running;
  final ModelSelection? model;
  final SubagentMode mode;
  final SubagentAddress? address;
  final String? label;
  final AgentRunState? runState;

  bool get openable => member.lead || (mode != SubagentMode.external && address != null);

  /// Historical lifecycle failures win over current activity.
  AgentRunState get state => switch (member.phase) {
    'failed' => AgentRunState.failed,
    'provisioning' => AgentRunState.running,
    _ => runState ?? (running ? AgentRunState.running : AgentRunState.idle),
  };

  String get stateLabel => switch (member.phase) {
    'provisioning' => appL10n.statePreparing,
    'failed' => appL10n.commonFailed,
    _ => state.label,
  };
}

/// Current Hosts publish the task board and subagent tree separately. Preserve
/// the old roster when supplied by a legacy Host; otherwise derive every row
/// from catalog identity and the member Session's activity.
List<TeamMemberView> teamMembers(TeamSnapshot team, Map<String, SessionSummary> sessions, {String? leadId}) {
  if (team.members.isNotEmpty) {
    final root = leadId ?? team.members.where((m) => m.lead).firstOrNull?.id;
    final nodes = <String, SubagentNode>{
      if (root != null)
        for (final node in buildLineage(root, sessions).expand((n) => n.flattened)) node.id: node,
    };
    // A truly bare legacy roster has no parent metadata. Retain that old
    // address only when neither the Session list nor any catalog names it.
    // Known foreign roots and children below external nodes stay read-only.
    final catalogIds = {
      for (final session in sessions.values)
        for (final entry in session.projections.subagentCatalog ?? const <SubagentCatalogEntry>[]) entry.id,
    };
    SubagentAddress? addressOf(TeamMember member) {
      if (member.lead || root == null) return null;
      final node = nodes[member.id];
      if (node != null) return node.openable ? node.address : null;
      if (sessions.containsKey(member.id) || catalogIds.contains(member.id)) return null;
      return SubagentAddress(parentSessionId: root, childSessionId: member.id);
    }

    return [
      for (final member in team.members)
        TeamMemberView(
          member: member,
          running: sessions[member.id]?.running ?? false,
          model: sessions[member.id]?.projections.nextModel,
          mode:
              nodes[member.id]?.mode ?? sessions[member.id]?.projections.subagentIdentity?.mode ?? SubagentMode.unknown,
          address: addressOf(member),
        ),
    ];
  }
  if (leadId == null) return const [];
  final lead = sessions[leadId];
  return [
    TeamMemberView(
      member: TeamMember(id: leadId, name: 'lead', lead: true, phase: 'active'),
      running: lead?.running ?? false,
      model: lead?.projections.nextModel,
      runState: _stateOf(lead),
    ),
    for (final node in buildLineage(leadId, sessions).expand((n) => n.flattened))
      TeamMemberView(
        member: TeamMember(id: node.id, name: node.name ?? node.id, lead: false, phase: 'active'),
        running: node.running,
        model: sessions[node.id]?.projections.nextModel,
        mode: node.mode,
        address: node.openable ? node.address : null,
        label: node.label,
        runState: node.mode == SubagentMode.continuable && !node.running ? AgentRunState.idle : node.state,
      ),
  ];
}

/// Recent messages plus the members whose logs could not be read. A successful
/// empty snapshot is different from a failed or prematurely closed follow.
class TeamMessagesSnapshot {
  const TeamMessagesSnapshot({this.messages = const [], this.unreadableMembers = const <String>{}});

  final List<TeamMessage> messages;
  final Set<String> unreadableMembers;
}

class _MemberInbox {
  _MemberInbox(this.id, this.address);

  final String id;
  final SubagentAddress? address;
  final messages = <int, TeamMessage>{};
  bool pending = true;
  bool hasSnapshot = false;
  bool unreadable = false;
  SessionFollowEpoch? epoch;
  StreamSubscription<DshEvent>? subscription;
  Timer? timeout;

  bool record(SessionLogEvent event) {
    final message = TeamMessage.fromEvent(id, event);
    if (message == null) return false;
    messages[event.seq] = message;
    if (messages.length > 200) {
      final oldest = messages.keys.reduce((a, b) => a < b ? a : b);
      messages.remove(oldest);
    }
    return true;
  }

  void close() {
    timeout?.cancel();
    final sub = subscription;
    if (sub != null) {
      // A gated async* can fail while cancellation unwinds. This inbox is
      // already retired, so its cleanup must not leak into the next Host.
      unawaited(sub.cancel().catchError((Object _, StackTrace __) {}));
    }
  }
}

/// Owns one follow per browsable member for the lifetime of this Host view.
/// Activity/task-board updates reconcile the roster without reopening logs.
class _TeamInbox {
  _TeamInbox(this.client);

  final DshClient client;
  final _members = <String, _MemberInbox>{};
  final _output = StreamController<TeamMessagesSnapshot>();
  bool _disposed = false;

  Stream<TeamMessagesSnapshot> get stream => _output.stream;

  void reconcile(List<TeamMemberView> roster) {
    final desired = <String, SubagentAddress?>{};
    for (final view in roster.where((m) => m.openable)) {
      if (view.address case final address?) client.routeSubagent(address);
      // routeSubagent preserves an already resolved mode when a catalog only
      // says unknown. Compare the address the client will actually follow.
      final effective = client.subagentRoute(view.member.id);
      if (effective?.mode != SubagentMode.external) desired[view.member.id] = effective;
    }
    var removed = false;
    for (final entry in _members.entries.toList()) {
      if (!desired.containsKey(entry.key) || desired[entry.key] != entry.value.address) {
        _members.remove(entry.key);
        entry.value.close();
        removed = true;
      }
    }
    final added = <_MemberInbox>[];
    for (final entry in desired.entries) {
      if (_members.containsKey(entry.key)) continue;
      final inbox = _MemberInbox(entry.key, entry.value);
      _members[entry.key] = inbox;
      added.add(inbox);
    }
    for (final inbox in added) {
      inbox.timeout = Timer(const Duration(seconds: 20), () => _failed(inbox));
      try {
        inbox.subscription = client
            .watch(
              inbox.id,
              options: const WatchOptions(
                assistantStream: false,
                turnWindow: null,
                maxMessages: 200,
                includeHostEvents: false,
                includeConnectionEvents: false,
                includeSyncEvents: true,
              ),
            )
            .listen(
              (event) => _onEvent(inbox, event),
              onError: (Object _, StackTrace __) => _failed(inbox),
              onDone: () {
                if (inbox.pending) _failed(inbox);
              },
              cancelOnError: true,
            );
      } catch (_) {
        _failed(inbox);
      }
    }
    if (removed || added.isNotEmpty || _members.isEmpty) _publish();
  }

  bool _current(_MemberInbox inbox) => !_disposed && identical(_members[inbox.id], inbox);

  void _failed(_MemberInbox inbox) {
    if (!_current(inbox)) return;
    inbox.timeout?.cancel();
    inbox.pending = false;
    inbox.hasSnapshot = false;
    inbox.unreadable = true;
    _publish();
  }

  void _onEvent(_MemberInbox inbox, DshEvent event) {
    if (!_current(inbox)) return;
    switch (event) {
      case SessionSyncEvent(:final epoch):
        inbox.epoch = epoch;
        inbox.hasSnapshot = false;
      case SessionSnapshotEvent():
        if (event.sessionId != inbox.id || event.followEpoch?.isCurrent == false) return;
        inbox.epoch = event.followEpoch;
        inbox.timeout?.cancel();
        if (!event.isResync) inbox.messages.clear();
        for (final row in event.events) {
          inbox.record(row);
        }
        inbox.pending = false;
        inbox.hasSnapshot = true;
        inbox.unreadable = false;
        _publish();
      case SessionLogEvent():
        if (!inbox.hasSnapshot || inbox.epoch?.isCurrent == false) return;
        if (inbox.record(event)) _publish();
      default:
        break;
    }
  }

  void _publish() {
    if (_disposed || _members.values.any((m) => m.pending)) return;
    final messages = [for (final inbox in _members.values) ...inbox.messages.values];
    messages.sort((a, b) {
      final time = b.time.compareTo(a.time);
      if (time != 0) return time;
      // Sequences are local to recipients. The recipient id gives different
      // logs a deterministic order without inventing a global sequence.
      final recipient = a.recipientId.compareTo(b.recipientId);
      return recipient != 0 ? recipient : b.seq.compareTo(a.seq);
    });
    _output.add(
      TeamMessagesSnapshot(
        messages: List.unmodifiable(messages),
        unreadableMembers: Set.unmodifiable({
          for (final inbox in _members.values)
            if (inbox.unreadable) inbox.id,
        }),
      ),
    );
  }

  void dispose() {
    _disposed = true;
    for (final inbox in _members.values) {
      inbox.close();
    }
    _members.clear();
    unawaited(_output.close());
  }
}

/// The team's live inbox union, newest first. Each Host build owns its follows;
/// retired Host/member callbacks cannot publish into the next build.
final teamMessagesProvider = StreamProvider.autoDispose.family<TeamMessagesSnapshot, String>((ref, leadId) {
  final client = ref.watch(activeConnectionProvider.select((c) => c.value?.client));
  if (client == null) return Stream.value(const TeamMessagesSnapshot());
  final inbox = _TeamInbox(client);
  ref.onDispose(inbox.dispose);
  void reconcile() {
    final team = ref.read(teamProvider(leadId)).value;
    inbox.reconcile(team == null ? const [] : teamMembers(team, ref.read(hostSessionsProvider), leadId: leadId));
  }

  ref.listen(teamProvider(leadId), (_, __) => reconcile());
  ref.listen(hostSessionsProvider, (_, __) => reconcile());
  reconcile();
  return inbox.stream;
});

// -----------------------------------------------------------------------------
// Navigation

/// Opens [address]'s child conversation in the chat: routes it through its
/// parent, then makes it current.
void selectSubagent(WidgetRef ref, SubagentAddress address) {
  ref.read(activeConnectionProvider).value?.client.routeSubagent(address);
  ref.read(currentSessionProvider.notifier).select(address.childSessionId);
}

/// Opens [sessionId] (a root conversation, or a child the session list
/// knows) in the chat.
void selectConversation(WidgetRef ref, String sessionId) {
  final parent = ref.read(subagentParentProvider(sessionId));
  if (parent != null) {
    selectSubagent(ref, parent.address);
  } else {
    ref.read(currentSessionProvider.notifier).select(sessionId);
  }
}
