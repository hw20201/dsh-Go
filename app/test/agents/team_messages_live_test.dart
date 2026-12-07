import 'dart:async';

import 'package:dsh_app/state/agents_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

class _Follow {
  _Follow(this.address, this.options) {
    events = StreamController<DshEvent>(onCancel: () => cancellations++);
  }

  final SubagentAddress? address;
  final WatchOptions options;
  late final StreamController<DshEvent> events;
  int cancellations = 0;
}

class _LiveClient extends DshClient {
  _LiveClient() : super(DshConnection(Uri.parse('http://127.0.0.1:9')));

  final follows = <String, List<_Follow>>{};

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) {
    final follow = _Follow(subagentRoute(sessionId), options);
    (follows[sessionId] ??= []).add(follow);
    return follow.events.stream;
  }

  _Follow latest(String id) => follows[id]!.last;

  void snapshot(String id, {List<Map<String, Object?>> records = const [], bool resync = false}) {
    latest(id).events.add(
      SessionSnapshotEvent.fromJson(id, {
        'cursor': records.isEmpty ? -1 : records.last['seq'],
        'hasMore': false,
        'records': [
          for (final row in records) {'type': 'event', 'event': row},
        ],
      }, isResync: resync),
    );
  }

  void seed({String prefix = 'initial'}) {
    for (final id in follows.keys) {
      snapshot(id, records: [_message(1, '$prefix $id')]);
    }
  }

  @override
  Future<void> close() async {
    for (final follow in follows.values.expand((rows) => rows)) {
      await follow.events.close();
    }
    await super.close();
  }
}

const _time = 1792822300000;

Map<String, Object?> _message(int seq, String text, {int time = _time}) => {
  'seq': seq,
  'time': time,
  'type': 'user/message',
  'data': {
    'id': 'message-$seq',
    'role': 'user',
    'source': {'kind': 'agent-message', 'form': 'relay', 'senderSessionId': parentId},
    'content': [
      {'type': 'text', 'text': 'Agent lead sent a message: '},
      {'type': 'text', 'text': text},
    ],
  },
};

class _Sessions extends Notifier<Map<String, SessionSummary>> {
  _Sessions(this.initial);
  final Map<String, SessionSummary> initial;

  @override
  Map<String, SessionSummary> build() => initial;

  void replace(Map<String, SessionSummary> next) => state = next;
}

final _sessions = NotifierProvider<_Sessions, Map<String, SessionSummary>>(
  () => throw UnimplementedError('test override required'),
);

class _Connection extends Notifier<HostConnection> {
  _Connection(this.initial);
  final HostConnection initial;

  @override
  HostConnection build() => initial;

  void select(_LiveClient client) => state = HostConnection(client: client, isLocal: false);
}

final _connection = NotifierProvider<_Connection, HostConnection>(
  () => throw UnimplementedError('test override required'),
);

class _Board extends TeamController {
  _Board(super.leadId, this.initial);
  final TeamSnapshot initial;

  @override
  AsyncValue<TeamSnapshot?> build() => AsyncData(initial);

  void replace(TeamSnapshot next) => state = AsyncData(next);
}

ProviderContainer _open(_LiveClient client, {TeamSnapshot? team, Map<String, SessionSummary>? sessions}) {
  final rows = sessions ?? sampleCatalogTeamSessions();
  final container = ProviderContainer(
    overrides: [
      _connection.overrideWith(() => _Connection(HostConnection(client: client, isLocal: false))),
      activeConnectionProvider.overrideWith((ref) => AsyncData(ref.watch(_connection))),
      _sessions.overrideWith(() => _Sessions(rows)),
      hostSessionsProvider.overrideWith((ref) => ref.watch(_sessions)),
      teamProvider.overrideWith2((id) => _Board(id, team ?? rows[parentId]!.projections.agentTeam!)),
    ],
  );
  addTearDown(client.close);
  addTearDown(container.dispose);
  container.listen(teamMessagesProvider(parentId), (_, __) {}, fireImmediately: true);
  return container;
}

// ProviderContainer.pump flushes provider work, but a member event still has
// to pass through both async controllers before the union is observable.
Future<void> _flushInbox(ProviderContainer container) async {
  await container.pump();
  await Future<void>.delayed(Duration.zero);
  await container.pump();
}

TeamMessagesSnapshot _shown(ProviderContainer container) => container.read(teamMessagesProvider(parentId)).requireValue;

void main() {
  test('task-only board keeps five passive follows and applies append/resync with stable ties', () async {
    final client = _LiveClient();
    final container = _open(client);
    await _flushInbox(container);
    expect(client.follows.keys.toSet(), {parentId, reviewerId, testsId, nestedId, brokenId});
    expect(client.latest(nestedId).address?.parentSessionId, reviewerId);
    expect(client.latest(brokenId).address?.mode, SubagentMode.oneShot);
    for (final follow in client.follows.values.map((rows) => rows.single)) {
      expect(follow.options.assistantStream, isFalse);
      expect(follow.options.activate, isFalse);
      expect(follow.options.includeSyncEvents, isTrue);
    }
    client.seed();
    await _flushInbox(container);
    final expected = client.follows.keys.toList()..sort();
    expect(_shown(container).messages.map((m) => m.recipientId), expected);
    expect(_shown(container).unreadableMembers, isEmpty);

    final next = _message(2, 'append while activity is unchanged', time: _time + 1);
    client.latest(parentId).events.add(SessionLogEvent.fromJson(next));
    client.latest(parentId).events.add(SessionLogEvent.fromJson(next));
    await _flushInbox(container);
    expect(_shown(container).messages.first.text, 'append while activity is unchanged');
    expect(_shown(container).messages, hasLength(6));

    client.snapshot(parentId, records: [_message(1, 'initial $parentId'), next], resync: true);
    client
        .latest(parentId)
        .events
        .add(SessionLogEvent.fromJson(_message(3, 'same time, later recipient sequence', time: _time + 1)));
    await _flushInbox(container);
    expect(_shown(container).messages.take(2).map((m) => m.seq), [3, 2]);
    expect(_shown(container).messages, hasLength(7));
    expect(client.follows.values.map((rows) => rows.length), everyElement(1));
    expect(client.follows.values.expand((rows) => rows).map((f) => f.cancellations), everyElement(0));
  });

  test('activity, task updates and unknown catalog modes do not reopen effective routes', () async {
    final client = _LiveClient();
    final container = _open(client);
    await _flushInbox(container);
    client.seed();
    await _flushInbox(container);
    var emissions = 0;
    container.listen(teamMessagesProvider(parentId), (_, __) => emissions++);
    final rows = sampleCatalogTeamSessions();
    final lead = rows[parentId]!;
    rows[parentId] = lead.copyWith(
      projections: SessionProjections(11, {
        ...lead.projections.values,
        'subagentCatalog': [
          for (final entry in lead.projections.subagentCatalog!)
            {'id': entry.id, 'name': entry.name, if (entry.id != brokenId) 'mode': entry.mode.wire},
        ],
      }),
    );
    final broken = rows[brokenId]!;
    rows[brokenId] = broken.copyWith(
      projections: SessionProjections(11, {...broken.projections.values}..remove('subagent')),
    );
    rows[testsId] = rows[testsId]!.copyWith(running: false, updatedAt: agentsNow.add(const Duration(minutes: 1)));
    rows['unrelated'] = SessionSummary.fromJson({'sessionId': 'unrelated'});
    container.read(_sessions.notifier).replace(rows);
    (container.read(teamProvider(parentId).notifier) as _Board).replace(const TeamSnapshot());
    container.read(_connection.notifier).select(client);
    await _flushInbox(container);
    expect(client.subagentRoute(brokenId)?.mode, SubagentMode.oneShot);
    expect(client.follows.values.map((rows) => rows.length), everyElement(1));
    expect(client.follows.values.expand((rows) => rows).map((f) => f.cancellations), everyElement(0));
    expect(emissions, 0);
  });

  test('reparenting replaces only that inbox and external conversion retires it', () async {
    final client = _LiveClient();
    final container = _open(client);
    await _flushInbox(container);
    client.seed();
    await _flushInbox(container);
    final previous = client.latest(nestedId);
    final rows = sampleCatalogTeamSessions();
    final nested = rows[nestedId]!;
    rows[nestedId] = SessionSummary(
      sessionId: nestedId,
      updatedAt: nested.updatedAt,
      running: false,
      blank: false,
      agentAvailable: false,
      origin: 'subagent',
      parentSessionId: testsId,
      projections: nested.projections,
    );
    final tester = rows[testsId]!;
    rows[testsId] = tester.copyWith(
      projections: SessionProjections(11, {
        ...tester.projections.values,
        'subagentCatalog': [
          {'id': nestedId, 'mode': 'continuable', 'name': 'checker'},
        ],
      }),
    );
    container.read(_sessions.notifier).replace(rows);
    await _flushInbox(container);
    expect(previous.cancellations, 1);
    expect(client.latest(nestedId).address?.parentSessionId, testsId);
    expect(client.follows[nestedId], hasLength(2));
    for (final id in [parentId, reviewerId, testsId, brokenId]) {
      expect(client.follows[id], hasLength(1));
    }
    previous.events.add(SessionLogEvent.fromJson(_message(20, 'retired parent callback')));
    client.snapshot(nestedId, records: [_message(2, 'new parent inbox')]);
    await _flushInbox(container);
    expect(_shown(container).messages.map((m) => m.text), contains('new parent inbox'));
    expect(_shown(container).messages.map((m) => m.text), isNot(contains('retired parent callback')));
    rows[testsId] = tester.copyWith(
      projections: SessionProjections(12, {
        ...tester.projections.values,
        'subagentCatalog': [
          {'id': nestedId, 'mode': 'external', 'name': 'checker'},
        ],
      }),
    );
    container.read(_sessions.notifier).replace({...rows});
    await _flushInbox(container);
    expect(client.latest(nestedId).cancellations, 1);
    expect(_shown(container).messages.map((m) => m.recipientId), isNot(contains(nestedId)));
    expect(client.follows[nestedId], hasLength(2));
  });

  test('retired follow epochs and old Host callbacks cannot replace the active inbox', () async {
    final b = _LiveClient();
    addTearDown(b.close);
    final a = _LiveClient();
    final container = _open(a);
    await _flushInbox(container);
    a.seed(prefix: 'host A');
    await _flushInbox(container);
    final retired = SessionFollowEpoch()..retire();
    a.latest(parentId).events.add(SessionSyncEvent(retired));
    a.latest(parentId).events.add(SessionLogEvent.fromJson(_message(2, 'retired epoch append')));
    final stale = SessionSnapshotEvent.fromJson(parentId, {
      'cursor': 2,
      'records': [
        {'event': _message(2, 'retired epoch snapshot')},
      ],
    });
    a.latest(parentId).events.add(stale.withEvents(stale.events, followEpoch: retired));
    await _flushInbox(container);
    expect(_shown(container).messages.map((m) => m.text), everyElement(startsWith('host A')));

    container.read(_connection.notifier).select(b);
    await _flushInbox(container);
    b.seed(prefix: 'host B');
    await _flushInbox(container);
    for (final follow in a.follows.values.expand((rows) => rows)) {
      expect(follow.cancellations, 1);
      follow.events.add(SessionLogEvent.fromJson(_message(3, 'late old Host append')));
    }
    await _flushInbox(container);
    expect(_shown(container).messages.map((m) => m.text), everyElement(startsWith('host B')));
    expect(_shown(container).unreadableMembers, isEmpty);
  });

  test('legacy roster never opens explicit foreign/external inboxes but retains bare compatibility', () async {
    final rows = sampleCatalogTeamSessions();
    rows['foreign'] = SessionSummary.fromJson({
      'sessionId': 'foreign',
      'origin': 'subagent',
      'parentSessionId': 'another-root',
    });
    final client = _LiveClient();
    final container = _open(
      client,
      sessions: rows,
      team: const TeamSnapshot(
        members: [
          TeamMember(id: parentId, name: 'lead', lead: true, phase: 'active'),
          TeamMember(id: nestedId, name: 'nested', lead: false, phase: 'active'),
          TeamMember(id: externalId, name: 'external', lead: false, phase: 'active'),
          TeamMember(id: 'foreign', name: 'foreign', lead: false, phase: 'active'),
          TeamMember(id: 'bare', name: 'bare', lead: false, phase: 'active'),
        ],
      ),
    );
    await _flushInbox(container);
    expect(client.follows.keys.toSet(), {parentId, nestedId, 'bare'});
    expect(client.latest(nestedId).address?.parentSessionId, reviewerId);
    expect(client.latest('bare').address?.parentSessionId, parentId);
    client.seed();
    await _flushInbox(container);
    expect(_shown(container).unreadableMembers, isEmpty);
    expect(_shown(container).messages, hasLength(3));
  });
}
