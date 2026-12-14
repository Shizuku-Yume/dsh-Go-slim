import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/chat_state.dart';
import '../ui/chat/run_info.dart';

enum LiveChipMode {
  status('status', '状态'),
  clock('clock', '计时'),
  step('step', '步数');

  const LiveChipMode(this.wire, this.label);

  final String wire;
  final String label;

  static LiveChipMode parse(String? raw) => switch (raw) {
        'clock' => LiveChipMode.clock,
        'step' => LiveChipMode.step,
        _ => LiveChipMode.status,
      };
}

class LiveChipModeController extends Notifier<LiveChipMode> {
  static const _prefsKey = 'live_island_chip_mode';

  @override
  LiveChipMode build() {
    unawaited(_restore());
    return LiveChipMode.status;
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = LiveChipMode.parse(prefs.getString(_prefsKey));
    if (state != saved) {
      state = saved;
    }
  }

  Future<void> set(LiveChipMode mode) async {
    if (state == mode) return;
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, mode.wire);
  }
}

final liveIslandChipModeProvider =
    NotifierProvider<LiveChipModeController, LiveChipMode>(LiveChipModeController.new);

class LiveIslandMutsumiVoiceController extends Notifier<bool> {
  static const _prefsKey = 'live_island_mutsumi_voice';
  final _preferences = SharedPreferences.getInstance();
  bool _changed = false;

  @override
  bool build() {
    unawaited(_restore());
    return true;
  }

  Future<void> _restore() async {
    final prefs = await _preferences;
    if (ref.mounted && !_changed) state = prefs.getBool(_prefsKey) ?? true;
  }

  Future<void> set(bool enabled) async {
    _changed = true;
    state = enabled;
    final prefs = await _preferences;
    if (!await prefs.setBool(_prefsKey, enabled)) {
      throw StateError('Could not save the Mutsumi live-island voice setting');
    }
  }
}

final liveIslandMutsumiVoiceProvider =
    NotifierProvider<LiveIslandMutsumiVoiceController, bool>(
      LiveIslandMutsumiVoiceController.new,
    );

class LiveTurnDetails {
  const LiveTurnDetails({
    required this.stepCount,
    required this.modelName,
    required this.activityLine,
    required this.todoDone,
    required this.todoTotal,
    required this.turnStart,
  });

  final int stepCount;
  final String modelName;
  final String activityLine;
  final int todoDone;
  final int todoTotal;
  final DateTime? turnStart;

  @override
  bool operator ==(Object other) =>
      other is LiveTurnDetails &&
      other.stepCount == stepCount &&
      other.modelName == modelName &&
      other.activityLine == activityLine &&
      other.todoDone == todoDone &&
      other.todoTotal == todoTotal &&
      other.turnStart == turnStart;

  @override
  int get hashCode => Object.hash(stepCount, modelName, activityLine, todoDone, todoTotal, turnStart);
}

String _shortModelName(String? raw) {
  if (raw == null || raw.trim().isEmpty) return '';
  final trimmed = raw.trim();
  final slash = trimmed.lastIndexOf('/');
  return slash >= 0 && slash + 1 < trimmed.length ? trimmed.substring(slash + 1) : trimmed;
}

LiveTurnDetails? liveTurnDetailsOf(ChatState s) {
  final activity = runActivityOf(s);
  final turn = s.runningTurn;
  if (activity == null && turn == null) return null;

  final stepCount = turn?.spans.where((sp) => sp.kind == TraceKind.model).length ?? 0;
  final modelName = _shortModelName(turn?.lastModel.model);

  final parts = <String>[];
  if (activity != null) {
    if (activity.title.trim().isNotEmpty) {
      parts.add(activity.title.trim());
    }
    final detail = activity.detail.trim();
    final narration = activity.narration?.trim() ?? '';
    final sub = detail.isNotEmpty ? detail : narration;
    if (sub.isNotEmpty && sub != activity.title.trim()) {
      parts.add(sub);
    }
  }

  return LiveTurnDetails(
    stepCount: stepCount,
    modelName: modelName,
    activityLine: parts.join(' · '),
    todoDone: activity?.todoDone ?? 0,
    todoTotal: activity?.todoTotal ?? 0,
    turnStart: activity?.turnStart ?? turn?.start,
  );
}
