import 'package:hobs/api/models.dart';

const gatewayCases = [
  (
    kind: SystemTurnKind.delegationDone,
    wire: 'async_delegation_complete',
    raw: '[ASYNC DELEGATION COMPLETE — deleg_abcd]\nOriginal goal: Research',
  ),
  (
    kind: SystemTurnKind.delegationBatch,
    wire: 'async_delegation_complete',
    raw: '[ASYNC DELEGATION BATCH COMPLETE — deleg_efgh]\nResults',
  ),
  (
    kind: SystemTurnKind.delegationFailed,
    wire: 'async_delegation_complete',
    raw: '[ASYNC DELEGATION TASK FAILED — deleg_efgh, task 1/2]\nTask: Review',
  ),
  (
    kind: SystemTurnKind.processDone,
    wire: 'process_complete',
    raw: '[IMPORTANT: Background process proc_a completed normally (exit code 0).\nCommand: test\nOutput: ok]',
  ),
  (
    kind: SystemTurnKind.agentMessage,
    wire: 'internal_notification',
    raw: 'Message from 🤖 Analytik (@analytik): Review',
  ),
];
