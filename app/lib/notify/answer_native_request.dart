import 'package:dsh_client/dsh_client.dart';

/// Answers a displayed native request only in the generation that presented it.
Future<bool> answerNativeRequest({
  required DshClient client,
  required MuxGeneration generation,
  required String eventId,
  required Map<String, Object?> outcome,
  required bool Function() current,
}) async {
  if (!identical(client.mux.generation, generation) || !current()) return false;
  // The general respondHostEvent API waits for a ready generation and retries
  // a stale clientId. An already displayed native choice must do neither.
  await client.rpc.call(r'$events/result', {'clientId': generation.clientId, 'eventId': eventId, 'outcome': outcome});
  // An accepted old RPC remains a fact, but cannot clear a redelivered request.
  if (identical(client.mux.generation, generation) && current()) {
    client.mux.resolvePendingRequest(eventId);
  }
  return true;
}

/// Answers a native approval only in the generation that displayed it.
Future<bool> answerNativeApproval({
  required DshClient client,
  required MuxGeneration generation,
  required ApprovalRequest request,
  required ApprovalDecision decision,
  required bool Function() current,
}) async {
  if (decision != ApprovalDecision.allowOnce && decision != ApprovalDecision.reject) return false;
  return answerNativeRequest(
    client: client,
    generation: generation,
    eventId: request.eventId,
    outcome: {'kind': 'result', 'value': decision.wire},
    current: current,
  );
}
