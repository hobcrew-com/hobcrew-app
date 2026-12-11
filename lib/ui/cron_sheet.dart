import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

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

class _CronSheetState extends State<CronSheet> {
  late Future<List<CronJob>> _jobs = widget.app.cronJobs(widget.hob);

  /// The job whose detail is open, by id.
  String? _open;

  /// Switch positions the server has not confirmed yet, by job id.
  final Map<String, bool> _switching = {};

  /// Jobs a manual run was just asked for, by id.
  final Set<String> _triggering = {};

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
                        onPressed: _reload,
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
        switching: _switching.containsKey(job.id),
        triggering: _triggering.contains(job.id),
        onEnabled: (on) => _setEnabled(open, on),
        onTrigger: () => _trigger(open),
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
          switching: _switching.containsKey(job.id),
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
    final schedule = _scheduleText(s, job.schedule);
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
                    child: Text(job.name, style: theme.textTheme.titleMedium),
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
                Text(
                  job.prompt.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
              ],
              _JobFact(
                icon: Icons.schedule_outlined,
                text: status,
                color: job.paused ? cs.onSurfaceVariant : cs.primary,
              ),
              if (status != schedule)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 26, top: 2),
                  child: Text(
                    schedule,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              _JobFact(icon: Icons.outbound_outlined, text: destination),
              if (job.lastRun != null || job.failed) ...[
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
    required this.onEnabled,
    required this.onTrigger,
    required this.onDelete,
  });

  final AppState app;
  final CronJob job;
  final bool switching;
  final bool triggering;
  final ValueChanged<bool> onEnabled;
  final VoidCallback onTrigger;
  final VoidCallback onDelete;

  @override
  State<_JobDetail> createState() => _JobDetailState();
}

class _JobDetailState extends State<_JobDetail> {
  late Future<List<CronRun>> _runs = widget.app.cronRuns(widget.job);
  bool _fullPrompt = false;

  @override
  void didUpdateWidget(_JobDetail old) {
    super.didUpdateWidget(old);
    // A reload after a run or a switch: the history may have grown.
    if (!identical(old.job, widget.job) &&
        (old.job.lastRun != widget.job.lastRun ||
            old.job.running != widget.job.running)) {
      _runs = widget.app.cronRuns(widget.job);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final s = Strings.of(context);
    final job = widget.job;
    final (badgeBg, badgeFg, icon) = _badge(cs, job);
    final label = theme.textTheme.labelLarge?.copyWith(
      color: cs.onSurfaceVariant,
    );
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
        Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: badgeBg, shape: BoxShape.circle),
              child: Icon(icon, size: 18, color: badgeFg),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _statusLine(s, job),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: job.paused ? cs.onSurfaceVariant : cs.primary,
                ),
              ),
            ),
            Text(s.jobOn, style: muted),
            const SizedBox(width: 4),
            Switch(
              value: job.enabled && job.state != 'paused',
              onChanged: widget.switching ? null : widget.onEnabled,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: widget.triggering || job.running
                    ? null
                    : widget.onTrigger,
                icon: widget.triggering
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow),
                label: Text(s.runNow),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: cs.error,
                ),
                onPressed: widget.onDelete,
                icon: const Icon(Icons.delete_outline),
                label: Text(s.deleteJob),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        fact(
          s.scheduleLabel,
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(schedule, style: theme.textTheme.bodyMedium),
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
        fact(
          s.resultLabel,
          Text(
            _deliverText(s, widget.app, job),
            style: theme.textTheme.bodyMedium,
          ),
        ),
        if (job.lastRun != null)
          fact(
            s.lastRunLabel,
            Text(
              '${dayTime(job.lastRun!)}${job.failed ? ', ${s.failedTag}' : ''}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: job.failed ? cs.error : null,
              ),
            ),
          ),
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
            if (snap.connectionState != ConnectionState.done) {
              return const SkeletonPulse(
                child: SkeletonBox(height: 56, radius: 12),
              );
            }
            if (snap.hasError) {
              return Text(
                s.runsLoadFailed(AppState.describeError(snap.error!)),
                style: muted?.copyWith(color: cs.error),
              );
            }
            final runs = snap.data!;
            if (runs.isEmpty) return Text(s.noRuns, style: muted);
            return Column(children: [for (final r in runs) _RunRow(run: r)]);
          },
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
    final (color, icon) = run.active
        ? (cs.tertiary, Icons.play_circle_outline)
        : run.failed
        ? (cs.error, Icons.error_outline)
        : (cs.primary, Icons.check_circle_outline);
    final details = [
      if (run.active) s.runningNow,
      if (run.duration != null) s.runDuration(_duration(run.duration!)),
      if (run.toolCalls > 0) s.toolCallCount(run.toolCalls),
      if (run.failed) s.failedTag,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(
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
                      color: run.failed ? cs.error : cs.onSurfaceVariant,
                    ),
                  ),
              ],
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
