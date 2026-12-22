import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/hermes_http.dart';
import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import '../state/cron_schedule.dart';
import 'cron_editor.dart';
import 'flow_layout.dart';
import 'format.dart';
import 'placeholders.dart';
import 'sheets.dart';
import 'theme.dart';

/// The Hob's scheduled jobs, like the dashboard's "Scheduled jobs" rail:
/// switch them on and off, run one now, look at its runs, delete it, or
/// schedule a new one. A side sheet on wide windows, a tall bottom sheet on
/// phones; a job's detail opens in the same sheet.
Future<void> showCronSheet(BuildContext context, Hob hob) {
  final app = context.read<AppState>();
  return showScreenSheet<void>(
    context,
    kind: SheetKind.side,
    dragHandle: true,
    builder: (_) => CronSheet(app: app, hob: hob),
  );
}

class CronSheet extends StatefulWidget {
  const CronSheet({super.key, required this.app, required this.hob});

  final AppState app;
  final Hob hob;

  @override
  State<CronSheet> createState() => _CronSheetState();
}

enum _Stop { sending, waiting, unknown, unsupported }

class _CronSheetState extends State<CronSheet> {
  late final String _account;

  @override
  void initState() {
    super.initState();
    _account = widget.app.activeId;
  }

  final _stops = <String, _Stop>{};
  bool get _current => mounted && widget.app.activeId == _account;

  Future<void> _stop(CronJob job) async {
    if (!_current || _stops.containsKey(job.id)) return;
    final s = Strings.of(context);
    final next = job.nextRun;
    final confirmed = await showConfirmSheet(
      context,
      title: s.stopRunTitle,
      message: [
        s.stopRunMessage(job.name),
        if (job.hasNextRun && next != null && next.isAfter(DateTime.now()))
          s.cronNext(dayTime(next)),
      ].join('\n'),
      confirmLabel: s.stopRun,
      cancelLabel: s.keepRunning,
      destructive: true,
    );
    if (!confirmed || !_current || _stops.containsKey(job.id)) return;
    setState(() => _stops[job.id] = _Stop.sending);
    try {
      final accepted = await widget.app.stopCron(
        widget.hob,
        job,
        accountId: _account,
      );
      if (!_current) return;
      if (!accepted) {
        setState(() => _stops.remove(job.id));
        if (mounted) {
          showToast(context, s.cronChanged, icon: Icons.info_outline);
        }
        _reload();
        return;
      }
    } catch (e) {
      if (_current) {
        setState(
          () => _stops[job.id] =
              e is HermesHttpException &&
                  (e.statusCode == 404 || e.statusCode == 405)
              ? _Stop.unsupported
              : _Stop.unknown,
        );
      }
      return;
    }
    await _verify(job);
  }

  /// Keep the detail on screen during polling. Rechecking an ambiguous
  /// response only reads state and cannot cancel a subsequent execution.
  Future<void> _verify(CronJob job, {bool retry = false}) async {
    setState(() => _stops[job.id] = _Stop.waiting);
    try {
      for (var i = 0; i < (retry ? 1 : 12); i++) {
        if (!retry) {
          await Future<void>.delayed(
            Duration(milliseconds: i < 3 ? 800 : 2000),
          );
        }
        if (!_current) return;
        final jobs = await widget.app.cronJobs(widget.hob);
        if (!_current) return;
        final fresh = jobs.where((j) => j.id == job.id).firstOrNull;
        // A refused second trigger can obscure this execution in the
        // latest row. In that case consult the exact session verdict.
        final changed =
            fresh == null ||
            fresh.running && fresh.executionId != job.executionId;
        var finished =
            fresh != null && fresh.finishedExecution(job.executionId);
        if (!changed &&
            !finished &&
            !fresh.running &&
            fresh.latestId != job.executionId) {
          final runs = await widget.app.cronRuns(fresh);
          if (!_current) return;
          finished = runs.any(
            (r) => r.executionId == job.executionId && r.outcome != null,
          );
        }
        if (changed || finished || retry && fresh.running) {
          setState(() {
            _stops.remove(job.id);
            _jobs = Future.value(jobs);
          });
          return;
        }
      }
    } catch (_) {
      // The server may have received the stop even when our read failed.
    }
    if (_current) setState(() => _stops[job.id] = _Stop.unknown);
  }

  late Future<List<CronJob>> _jobs = widget.app.cronJobs(widget.hob);

  /// The job whose detail is open, by id.
  String? _open;

  /// Switch positions the server has not confirmed yet, by job id.
  final Map<String, bool> _switching = {};

  /// Jobs a manual run was just asked for, by id.
  final Set<String> _triggering = {};

  bool _pending(CronJob job) => switch (_stops[job.id]) {
    _Stop.sending || _Stop.waiting || _Stop.unknown => true,
    _ => false,
  };

  void _reload() {
    final jobs = widget.app.cronJobs(widget.hob);
    setState(() {
      _jobs = jobs;
    });
  }

  void _failed(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          Strings.of(context).jobUpdateFailed(AppState.describeError(e)),
        ),
      ),
    );
  }

  Future<void> _setEnabled(CronJob job, bool on) async {
    setState(() => _switching[job.id] = on);
    try {
      await widget.app.setCronEnabled(job, on);
      if (!mounted) return;
      final jobs = widget.app.cronJobs(widget.hob);
      await jobs.then((_) {}, onError: (_) {});
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _switching.remove(job.id);
      });
    } catch (e) {
      if (mounted) setState(() => _switching.remove(job.id));
      _failed(e);
    }
  }

  Future<void> _trigger(CronJob job) async {
    setState(() => _triggering.add(job.id));
    try {
      await widget.app.triggerCron(job);
      if (!mounted) return;
      showToast(
        context,
        Strings.of(context).runStarted,
        icon: Icons.play_circle_outline,
      );
      _reload();
    } catch (e) {
      _failed(e);
    } finally {
      if (mounted) setState(() => _triggering.remove(job.id));
    }
  }

  Future<void> _delete(CronJob job) async {
    final s = Strings.of(context);
    final ok = await showConfirmSheet(
      context,
      title: s.deleteJobTitle(job.name),
      message: s.deleteJobMessage,
      confirmLabel: s.deleteJob,
      cancelLabel: s.cancel,
      destructive: true,
      icon: Icons.delete_outline,
    );
    if (!ok || !mounted) return;
    try {
      await widget.app.deleteCron(job);
      if (!mounted) return;
      showToast(context, s.jobDeleted, icon: Icons.delete_outline);
      setState(() => _open = null);
      _reload();
    } catch (e) {
      _failed(e);
    }
  }

  Future<void> _create() async {
    final created = await CronEditorScreen.open(context, widget.hob);
    if (created == true && mounted) _reload();
  }

  /// [job] with the switch position the user just chose.
  CronJob _shown(CronJob job) {
    final on = _switching[job.id];
    if (on == null) return job;
    return CronJob(
      id: job.id,
      name: job.name,
      schedule: job.schedule,
      prompt: job.prompt,
      enabled: on,
      state: on ? 'scheduled' : 'paused',
      nextRun: job.nextRun,
      lastRun: job.lastRun,
      lastStatus: job.lastStatus,
      lastError: job.lastError,
      deliver: job.deliver,
      repeatTimes: job.repeatTimes,
      repeatCompleted: job.repeatCompleted,
      running: job.running,
      profile: job.profile,
      executionId: job.executionId,
      startedAt: job.startedAt,
      latestId: job.latestId,
      latestStatus: job.latestStatus,
      latestStartedAt: job.latestStartedAt,
      delivery: job.delivery,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = flowTheme(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    return Theme(
      data: theme,
      child: Material(
        type: MaterialType.transparency,
        child: FutureBuilder<List<CronJob>>(
          future: _jobs,
          builder: (context, snap) {
            final jobs = snap.data;
            final open = _open == null || jobs == null
                ? null
                : jobs.where((j) => j.id == _open).firstOrNull;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    open == null ? 20 : 8,
                    isWideWindow(context) ? 16 : sheetHandleGap,
                    8,
                    8,
                  ),
                  child: Row(
                    children: [
                      if (open != null)
                        IconButton(
                          tooltip: s.back,
                          onPressed: () => setState(() => _open = null),
                          icon: const BackButtonIcon(),
                        ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              open?.name ?? s.scheduledJobs,
                              style: flowHeadingStyle(theme, page: true),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              widget.hob.displayName,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: s.refresh,
                        onPressed:
                            open != null && _stops[open.id] == _Stop.unknown
                            ? () => _verify(open, retry: true)
                            : open != null && _pending(open)
                            ? null
                            : _reload,
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                ),
                Expanded(child: _body(context, snap, open)),
                if (open == null)
                  FlowFooter(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: _create,
                      icon: const Icon(Icons.add),
                      label: Text(s.newJob),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AsyncSnapshot<List<CronJob>> snap,
    CronJob? open,
  ) {
    final s = Strings.of(context);
    if (snap.connectionState != ConnectionState.done && !snap.hasData) {
      return const _JobsSkeleton();
    }
    if (snap.hasError) {
      return EmptyState(
        art: const EmptyArt(icon: Icons.cloud_off_outlined, error: true),
        title: s.jobsLoadFailed(AppState.describeError(snap.error!)),
        action: OutlinedButton(onPressed: _reload, child: Text(s.retry)),
      );
    }
    if (open != null) {
      final job = _shown(open);
      return _JobDetail(
        key: ValueKey('job-${job.id}'),
        app: widget.app,
        job: job,
        snapshot: open,
        reload: () {
          if (_current) _reload();
        },
        switching: _switching.containsKey(job.id) || _pending(job),
        triggering: _triggering.contains(job.id),
        onEnabled: (on) => _setEnabled(open, on),
        onTrigger: () => _trigger(open),
        stop: _stops[job.id],
        onStop: () => _stop(open),
        onCheck: () => _verify(open, retry: true),
        onRefresh: () async {
          final previous = _jobs;
          final jobs = await widget.app.cronJobs(widget.hob);
          if (!_current ||
              !identical(previous, _jobs) ||
              _pending(open) ||
              _switching.containsKey(open.id)) {
            return;
          }
          // A block body: setState refuses a callback that returns a Future.
          setState(() {
            _jobs = Future.value(jobs);
          });
        },
        onDelete: () => _delete(open),
      );
    }
    final jobs = snap.data!;
    if (jobs.isEmpty) {
      return EmptyState(
        art: const EmptyArt(icon: Icons.event_available_outlined),
        title: s.noJobs,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: jobs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final job = _shown(jobs[i]);
        return _JobCard(
          job: job,
          destination: _deliverText(s, widget.app, job),
          switching: _switching.containsKey(job.id) || _pending(job),
          onTap: () => setState(() => _open = job.id),
          onEnabled: (on) => _setEnabled(jobs[i], on),
        );
      },
    );
  }
}

/// The badge in front of a job: failed, paused, running or waiting.
(Color, Color, IconData) _badge(ColorScheme cs, CronJob job) => job.failed
    ? (cs.errorContainer, cs.onErrorContainer, Icons.error_outline)
    : job.paused
    ? (cs.surfaceContainerHighest, cs.onSurfaceVariant, Icons.pause)
    : job.running
    ? (cs.tertiaryContainer, cs.onTertiaryContainer, Icons.play_arrow)
    : (cs.primaryContainer, cs.onPrimaryContainer, Icons.schedule);

/// The next run or the state that is currently preventing it.
String _statusLine(Strings s, CronJob job) => job.running
    ? s.runningNow
    : job.paused
    ? s.paused
    : job.nextRun != null
    ? s.nextRun(dayTime(job.nextRun!))
    : _scheduleText(s, job.schedule);

String _deliverText(Strings s, AppState app, CronJob job) {
  final hob = job.deliverHob;
  if (hob != null) return s.chatWith(app.hobNamed(hob)?.displayName ?? hob);
  if (job.deliver == 'bot-chat' && job.profile != null) {
    return s.chatWith(app.hobNamed(job.profile!)?.displayName ?? job.profile!);
  }
  if (job.deliver == null || job.deliver == 'local') return s.deliverHistory;
  return job.deliver!;
}

String _scheduleText(Strings s, String schedule) {
  final parts = schedule.trim().split(RegExp(r'\s+'));
  if (parts case [final minute, final hour, final day, '*', final weekday]) {
    final m = int.tryParse(minute);
    final h = int.tryParse(hour);
    if (m == null || m < 0 || m > 59) return s.jobCustomSchedule;
    if (hour == '*' && day == '*' && weekday == '*') {
      return m == 0
          ? s.freqHourly
          : '${s.freqHourly} · :${minute.padLeft(2, '0')}';
    }
    if (h == null || h < 0 || h > 23) return s.jobCustomSchedule;
    final time =
        '${s.atTime} ${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
    if (day == '*') {
      if (weekday == '*') return '${s.freqDaily} · $time';
      if (weekday == '1-5') return '${s.freqWeekdays} · $time';
      final weekdayNumber = int.tryParse(weekday);
      if (weekdayNumber != null && weekdayNumber >= 0 && weekdayNumber <= 7) {
        return '${s.freqWeekly} · ${s.weekdaysShort[(weekdayNumber + 6) % 7]} · $time';
      }
    } else if (weekday == '*') {
      final dayNumber = int.tryParse(day);
      if (dayNumber != null && dayNumber >= 1 && dayNumber <= 31) {
        return '${s.freqMonthly} · ${s.onDay} $dayNumber · $time';
      }
    }
    return s.jobCustomSchedule;
  }
  final relative = RegExp(r'^(every )?([1-9][0-9]*)([mhd])$')
      .firstMatch(schedule);
  if (relative != null) {
    final unit = switch (relative[3]) {
      'h' => 'h',
      'd' => 'd',
      _ => 'min',
    };
    return s.jobRelativeSchedule('${relative[2]} $unit', relative[1] != null);
  }
  final expression =
      RegExp(r'^[*0-9/?,\-]+$').hasMatch(parts.first) &&
      CronSchedule.validExpression(schedule);
  return expression || schedule == '?' ? s.jobCustomSchedule : schedule;
}

class _JobCard extends StatelessWidget {
  const _JobCard({
    required this.job,
    required this.destination,
    required this.switching,
    required this.onTap,
    required this.onEnabled,
  });

  final CronJob job;
  final String destination;
  final bool switching;
  final VoidCallback onTap;
  final ValueChanged<bool> onEnabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final (badgeBg, badgeFg, icon) = _badge(cs, job);
    final status = _statusLine(s, job);
    final delivery = job.delivery;
    final last = job.latestStartedAt ?? job.lastRun;
    final schedule = _scheduleText(s, job.schedule);
    final title = Text(job.name, style: theme.textTheme.titleMedium);
    return FlowCard(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: badgeBg,
                    foregroundColor: badgeFg,
                    child: Icon(icon, size: 18),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: delivery == null
                        ? title
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              title,
                              Text(
                                job.paused ? s.paused : schedule,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                  ),
                  Semantics(
                    label: s.jobOn,
                    child: Switch(
                      value: !job.paused,
                      onChanged: switching ? null : onEnabled,
                    ),
                  ),
                ],
              ),
              if (job.prompt.trim().isNotEmpty) ...[
                if (delivery != null) const SizedBox(height: 8),
                Text(
                  job.prompt.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                if (delivery == null) const SizedBox(height: 8),
              ],
              if (delivery == null) ...[
                _JobFact(
                  icon: Icons.schedule_outlined,
                  text: status,
                  color: job.paused ? cs.onSurfaceVariant : cs.primary,
                ),
                if (status != schedule)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 26,
                      top: 2,
                    ),
                    child: Text(
                      schedule,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
                _JobFact(icon: Icons.outbound_outlined, text: destination),
              ],
              if (delivery != null) ...[
                const Divider(height: 22),
                Row(
                  children: [
                    if (last != null)
                      Expanded(
                        child: Text(
                          dayTime(last),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    Expanded(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _DeliveryLabel(delivery),
                      ),
                    ),
                  ],
                ),
              ] else if (job.lastRun != null || job.failed) ...[
                const SizedBox(height: 6),
                _JobFact(
                  icon: job.failed ? Icons.error_outline : Icons.history,
                  text: [
                    if (job.lastRun != null) s.lastRun(dayTime(job.lastRun!)),
                    if (job.failed) s.failedTag,
                  ].join(' · '),
                  color: job.failed ? cs.error : null,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _JobFact extends StatelessWidget {
  const _JobFact({required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = color ?? theme.colorScheme.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: foreground),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(color: foreground),
          ),
        ),
      ],
    );
  }
}

class _ScheduleChip extends StatelessWidget {
  const _ScheduleChip(this.schedule);

  final String schedule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        schedule,
        style: theme.textTheme.bodySmall?.copyWith(
          color: cs.onSurfaceVariant,
          fontFamily: HobsTheme.monoFamily,
        ),
      ),
    );
  }
}

/// "1 h 5 min", "3 min", "45 s".
String _duration(Duration d) {
  if (d.inMinutes < 1) return '${d.inSeconds} s';
  if (d.inHours < 1) return '${d.inMinutes} min';
  final m = d.inMinutes % 60;
  return m == 0 ? '${d.inHours} h' : '${d.inHours} h $m min';
}

/// One job in full: its switch, run now and delete, the schedule, where the
/// output goes, the prompt, and the latest runs.
class _JobDetail extends StatefulWidget {
  const _JobDetail({
    super.key,
    required this.app,
    required this.job,
    required this.switching,
    required this.triggering,
    required this.snapshot,
    required this.reload,
    required this.onEnabled,
    required this.onTrigger,
    required this.stop,
    required this.onStop,
    required this.onCheck,
    required this.onRefresh,
    required this.onDelete,
  });

  final AppState app;
  final CronJob job;
  final bool switching;
  final bool triggering;
  // The actual server row, before optimistic switch updates.
  final CronJob snapshot;
  final VoidCallback reload;
  final ValueChanged<bool> onEnabled;
  final VoidCallback onTrigger;
  final _Stop? stop;
  final VoidCallback onStop;
  final VoidCallback onCheck;
  final Future<void> Function() onRefresh;
  final VoidCallback onDelete;

  @override
  State<_JobDetail> createState() => _JobDetailState();
}

class _JobDetailState extends State<_JobDetail> {
  late Future<List<CronRun>> _runs = widget.app.cronRuns(widget.job);
  bool _fullPrompt = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _watchLiveRun();
  }

  void _watchLiveRun() {
    _timer?.cancel();
    // A server that cannot stop the run still reports when it ends.
    final stopping = widget.stop != null && widget.stop != _Stop.unsupported;
    if (!widget.job.running || stopping || widget.switching) return;
    _timer = Timer(const Duration(seconds: 5), () async {
      try {
        await widget.onRefresh();
      } catch (_) {
        // Keep the last known detail. A stop always revalidates it.
      }
      if (mounted) _watchLiveRun();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(_JobDetail old) {
    super.didUpdateWidget(old);
    _watchLiveRun();
    // A queued delivery can settle even when the last run is unchanged.
    if (!identical(old.snapshot, widget.snapshot)) {
      _runs = widget.app.cronRuns(widget.job);
    }
  }

  Future<void> _explain(CronDelivery delivery, DateTime? when) async {
    final account = widget.app.activeId;
    final name = widget.job.name;
    final check = await showContentSheet<bool>(
      context,
      kind: SheetKind.bottom,
      builder: (context) =>
          _DeliveryExplanation(name: name, when: when, delivery: delivery),
    );
    if (check == true && mounted && account == widget.app.activeId) {
      widget.reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final job = widget.job;
    final stop = widget.stop;
    final waiting = stop == _Stop.waiting || stop == _Stop.sending;
    final check = stop == _Stop.unknown;
    final running = job.running;
    final next = !job.paused && job.nextRun != null
        ? s.cronNext(dayTime(job.nextRun!))
        : null;
    final title = switch (stop) {
      _Stop.unknown => s.cronUnknown,
      _Stop.waiting => s.cronSent,
      _ when running => s.runningNow,
      _ when job.stopped => s.cronStopped,
      _ when job.failed => s.cronFailed,
      _ when job.completed => s.cronFinished,
      _ => _statusLine(s, job),
    };
    final subtitle = switch (stop) {
      _Stop.waiting => s.cronWaiting,
      _Stop.unsupported when running => s.cronUnsupported,
      _ when running =>
        job.startedAt == null ? null : s.runSince(clockTime(job.startedAt!)),
      _ when job.stopped || job.failed || job.completed =>
        job.paused ? s.paused : next,
      _ => null,
    };
    final delivery = job.delivery;
    final warning = check || (!running && job.failed);
    final icon = warning
        ? Icons.error_outline
        : running
        ? Icons.graphic_eq
        : job.stopped
        ? Icons.stop_circle_outlined
        : delivery != null
        ? Icons.check_circle_outline
        : job.paused
        ? Icons.pause
        : Icons.schedule;
    final label = theme.textTheme.titleSmall;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: cs.onSurfaceVariant,
    );
    final schedule = _scheduleText(s, job.schedule);
    final longPrompt = job.prompt.length > 400;

    Widget fact(String name, Widget value) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: label),
          const SizedBox(height: 4),
          value,
        ],
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        FlowCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 21,
                    backgroundColor: warning
                        ? cs.errorContainer
                        : running
                        ? cs.tertiaryContainer
                        : cs.primaryContainer,
                    foregroundColor: warning
                        ? cs.onErrorContainer
                        : running
                        ? cs.onTertiaryContainer
                        : cs.onPrimaryContainer,
                    child: Icon(icon, size: 23),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: InkWell(
                      onTap: delivery == null
                          ? null
                          : () => _explain(
                              delivery,
                              job.latestStartedAt ?? job.lastRun,
                            ),
                      borderRadius: BorderRadius.circular(8),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: delivery == null ? 0 : 48,
                        ),
                        child: Semantics(
                          liveRegion: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: warning
                                      ? cs.error
                                      : running
                                      ? cs.primary
                                      : cs.onSurface,
                                ),
                              ),
                              if (delivery != null) ...[
                                const SizedBox(height: 4),
                                _DeliveryLabel(delivery, info: true),
                                const SizedBox(height: 4),
                              ],
                              if (subtitle != null)
                                Text(subtitle, style: muted),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (!running ||
                  check ||
                  job.canStop && stop != _Stop.unsupported) ...[
                const SizedBox(height: 14),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: running && !check
                        ? cs.secondaryContainer
                        : Color.alphaBlend(
                            cs.primary.withValues(alpha: 0.15),
                            flowSurface(cs),
                          ),
                    foregroundColor: running && !check
                        ? cs.onSecondaryContainer
                        : cs.primary,
                    disabledForegroundColor: cs.onSurfaceVariant,
                  ),
                  onPressed: waiting || widget.triggering
                      ? null
                      : check
                      ? widget.onCheck
                      : widget.switching
                      ? null
                      : running
                      ? widget.onStop
                      : widget.onTrigger,
                  icon: waiting || widget.triggering
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          check
                              ? Icons.refresh
                              : running
                              ? Icons.stop_rounded
                              : Icons.play_arrow,
                        ),
                  label: Text(
                    waiting
                        ? s.cronStopping
                        : check
                        ? s.cronCheck
                        : running
                        ? s.stopRun
                        : s.runNow,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Icon(Icons.calendar_today_outlined, size: 20, color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.scheduleLabel, style: theme.textTheme.titleSmall),
                  Text(schedule, style: muted),
                  if (schedule == s.jobCustomSchedule && job.schedule != '?')
                    _ScheduleChip(job.schedule),
                  if (job.repeatTimes != null)
                    Text(
                      s.repeatProgress(job.repeatCompleted, job.repeatTimes!),
                      style: muted,
                    ),
                ],
              ),
            ),
            Semantics(
              label: s.jobOn,
              child: Switch(
                value: !job.paused,
                trackColor: widget.switching && !job.paused
                    ? WidgetStatePropertyAll(cs.primary.withValues(alpha: .72))
                    : null,
                thumbColor: widget.switching && !job.paused
                    ? WidgetStatePropertyAll(cs.onPrimary)
                    : null,
                onChanged: widget.switching ? null : widget.onEnabled,
              ),
            ),
          ],
        ),
        const Divider(height: 24),
        Row(
          children: [
            Icon(Icons.chat_bubble_outline, size: 20, color: cs.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.resultLabel, style: theme.textTheme.titleSmall),
                  Text(_deliverText(s, widget.app, job), style: muted),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        if (job.lastError != null)
          fact(
            s.lastErrorLabel,
            Text(
              job.lastError!,
              style: theme.textTheme.bodySmall?.copyWith(color: cs.error),
            ),
          ),
        if (job.prompt.isNotEmpty)
          fact(
            s.promptLabel,
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    longPrompt && !_fullPrompt
                        ? '${job.prompt.substring(0, 400).trimRight()}…'
                        : job.prompt,
                    style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
                  ),
                  if (longPrompt)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () =>
                          setState(() => _fullPrompt = !_fullPrompt),
                      child: Text(_fullPrompt ? s.showLess : s.showMore),
                    ),
                ],
              ),
            ),
          ),
        Text(s.runHistory, style: label),
        const SizedBox(height: 8),
        FutureBuilder<List<CronRun>>(
          future: _runs,
          builder: (context, snap) {
            // Polling a live run re-reads the history: keep the rows on
            // screen until the new ones arrive.
            if (snap.connectionState != ConnectionState.done && !snap.hasData) {
              return const SkeletonPulse(
                child: SkeletonBox(height: 56, radius: 12),
              );
            }
            if (snap.hasError) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.runsLoadFailed,
                    style: muted?.copyWith(color: cs.error),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() {
                      _runs = widget.app.cronRuns(job);
                    }),
                    icon: const Icon(Icons.refresh),
                    label: Text(s.retry),
                  ),
                ],
              );
            }
            final runs = snap.data!;
            final addLive =
                running &&
                !runs.any(
                  (r) =>
                      r.active &&
                      (r.executionId == null ||
                          r.executionId == job.executionId),
                );
            if (!addLive && runs.isEmpty) return Text(s.noRuns, style: muted);
            return Column(
              children: [
                if (addLive)
                  _RunRow(
                    run: CronRun(
                      id: job.executionId ?? '',
                      startedAt: job.startedAt,
                      active: true,
                    ),
                  ),
                for (final r in runs)
                  if (job.sendsToChat && r.delivery != null)
                    _DeliveryRow(
                      run: r,
                      delivery: r.delivery!,
                      onTap: () => _explain(r.delivery!, r.startedAt),
                    )
                  else
                    _RunRow(run: r),
              ],
            );
          },
        ),
        const SizedBox(height: 14),
        TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: cs.error,
            minimumSize: const Size.fromHeight(48),
          ),
          onPressed: widget.switching || widget.triggering
              ? null
              : widget.onDelete,
          icon: const Icon(Icons.delete_outline, size: 19),
          label: Text(s.deleteJob),
        ),
      ],
    );
  }
}

class _RunRow extends StatelessWidget {
  const _RunRow({required this.run});

  final CronRun run;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final (color, icon, status) = run.active
        ? (cs.primary, Icons.play_circle_outline, s.runningNow)
        : run.stopped
        ? (cs.secondary, Icons.stop_circle_outlined, s.cronStoppedTag)
        : run.failed
        ? (cs.error, Icons.error_outline, s.failedTag)
        : (cs.onSurfaceVariant, Icons.check_circle_outline, s.cronFinishedTag);
    final details = [
      if (run.duration != null && run.duration! > Duration.zero)
        s.runDuration(_duration(run.duration!)),
      if (run.toolCalls > 0) s.toolCallCount(run.toolCalls),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Icon(icon, size: 19, color: color),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  run.startedAt != null ? dayTime(run.startedAt!) : '—',
                  style: theme.textTheme.bodyMedium,
                ),
                if (details.isNotEmpty)
                  Text(
                    details,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              status,
              textAlign: TextAlign.end,
              style: theme.textTheme.labelMedium?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _JobsSkeleton extends StatelessWidget {
  const _JobsSkeleton();

  @override
  Widget build(BuildContext context) => SkeletonPulse(
    child: ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        for (var i = 0; i < 3; i++)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: SkeletonBox(height: 96, radius: 16),
          ),
      ],
    ),
  );
}

extension _DeliveryStyle on CronDelivery {
  Color color(ColorScheme cs) => switch (this) {
    CronDelivery.delivered => cs.primary,
    CronDelivery.queued => cs.secondary,
    CronDelivery.failed => cs.error,
  };

  IconData get icon => switch (this) {
    CronDelivery.delivered => Icons.mark_chat_read_outlined,
    CronDelivery.queued => Icons.schedule,
    CronDelivery.failed => Icons.sms_failed_outlined,
  };

  String label(Strings s) => switch (this) {
    CronDelivery.delivered => s.cronDelivered,
    CronDelivery.queued => s.cronQueued,
    CronDelivery.failed => s.cronDeliveryFailed,
  };
}

class _DeliveryLabel extends StatelessWidget {
  const _DeliveryLabel(this.delivery, {this.info = false});

  final CronDelivery delivery;
  final bool info;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = delivery.color(theme.colorScheme);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(delivery.icon, color: color, size: 17),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            delivery.label(Strings.of(context)),
            style:
                (info
                        ? theme.textTheme.labelLarge
                        : theme.textTheme.labelMedium)
                    ?.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ),
        if (info) ...[
          const SizedBox(width: 6),
          Icon(Icons.info_outline, color: color, size: 16),
        ],
      ],
    );
  }
}

class _DeliveryRow extends StatelessWidget {
  const _DeliveryRow({
    required this.run,
    required this.delivery,
    required this.onTap,
  });

  final CronRun run;
  final CronDelivery delivery;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = Strings.of(context);
    final duration = run.duration;
    final details = [
      s.cronFinishedTag,
      if (duration != null && duration.inSeconds > 0) _duration(duration),
      if (run.toolCalls > 0) s.toolCallCount(run.toolCalls),
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: theme.colorScheme.outlineVariant.withValues(alpha: .45),
            ),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    run.startedAt == null ? '—' : dayTime(run.startedAt!),
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    details,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: Align(
                alignment: Alignment.centerRight,
                child: _DeliveryLabel(delivery),
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _DeliveryExplanation extends StatelessWidget {
  const _DeliveryExplanation({
    required this.name,
    required this.when,
    required this.delivery,
  });

  final String name;
  final DateTime? when;
  final CronDelivery delivery;

  @override
  Widget build(BuildContext context) {
    final theme = flowTheme(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final color = delivery.color(cs);
    final queued = delivery == CronDelivery.queued;
    final (message, hint) = switch (delivery) {
      CronDelivery.delivered => (s.cronDeliveredInfo, null),
      CronDelivery.queued => (s.cronQueuedInfo, s.cronCheckHint),
      CronDelivery.failed => (s.cronDeliveryFailedInfo, s.cronRunAgainHint),
    };
    return Theme(
      data: theme,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          isWideWindow(context) ? 24 : sheetHandleGap,
          24,
          24,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(delivery.icon, size: 20, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    [name, if (when != null) dayTime(when!)].join(' · '),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              delivery.label(s),
              style: flowHeadingStyle(
                theme,
                page: true,
              )?.copyWith(color: color),
            ),
            const SizedBox(height: 8),
            Text(message, style: theme.textTheme.bodyLarge),
            if (hint != null) ...[
              const SizedBox(height: 16),
              Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.all(14),
                child: Text(hint, style: theme.textTheme.bodyMedium),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () => Navigator.pop(context, queued),
              child: Text(queued ? s.cronCheck : s.cronGotIt),
            ),
            if (queued)
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => Navigator.pop(context, false),
                child: Text(MaterialLocalizations.of(context).closeButtonLabel),
              ),
          ],
        ),
      ),
    );
  }
}
