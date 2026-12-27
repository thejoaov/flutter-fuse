/// Local activities with native countdowns and durable, session-scoped actions.
library;

import 'dart:convert';

import 'package:flutter/services.dart';

part 'src/composition.dart';

/// The OS decides whether to promote a [standard] notification.
enum AndroidLiveMode { standard, custom }

/// A full replacement of a session's presentation and optional local alert.
final class LiveActivity {
  const LiveActivity({
    required this.id,
    required this.title,
    required this.link,
    this.layout,
    this.compact,
    this.deadline,
    this.lastInteraction,
    this.inactivity,
    this.actions = const [],
    this.reminder,
    this.visible = true,
    this.androidMode = AndroidLiveMode.standard,
    this.data = const {},
  });

  final String id;
  final String title;
  final Uri link;
  final LiveBlock? layout;
  final String? compact;
  final DateTime? deadline;
  final DateTime? lastInteraction;
  final Duration? inactivity;
  final List<LiveAction> actions;
  final String? reminder;
  final bool visible;
  final AndroidLiveMode androidMode;
  final Map<String, String> data;

  /// The native runtime recalculates this after each accepted action.
  DateTime? get hideAt {
    if (inactivity == null) return null;
    _validateInactivity();
    final last = lastInteraction!;
    return (deadline?.isAfter(last) == true ? deadline! : last).add(
      inactivity!,
    );
  }

  void _validateInactivity() {
    if (inactivity != null &&
        (lastInteraction == null || inactivity!.inMilliseconds <= 0)) {
      throw ArgumentError(
        'Inactivity needs a positive duration and lastInteraction.',
      );
    }
  }

  /// Validates the composition before sending anything to the device.
  Map<String, Object> toJson() {
    _checkId(id);
    if (title.trim().isEmpty || !link.hasScheme) {
      throw ArgumentError('Supply a title and absolute deep link.');
    }
    _validateInactivity();
    if (compact?.trim().isEmpty == true || reminder?.trim().isEmpty == true) {
      throw ArgumentError('Provide nonempty compact and reminder text.');
    }
    if (actions.length > 2 ||
        actions.map((a) => a.id).toSet().length != actions.length ||
        (deadline == null && (actions.isNotEmpty || reminder != null))) {
      throw ArgumentError(
        'Use up to two unique actions and a reminder only with a deadline.',
      );
    }
    final body = <String, Object>{
      'id': id,
      'title': title,
      'link': link.toString(),
      'visible': visible,
      'custom': androidMode == AndroidLiveMode.custom,
      'data': data,
      if (layout != null) 'layout': layout!._encode(0),
      if (compact != null) 'compact': compact!,
      if (deadline != null) 'deadline': deadline!.millisecondsSinceEpoch,
      if (lastInteraction != null)
        'last': lastInteraction!.millisecondsSinceEpoch,
      if (inactivity != null) 'idle': inactivity!.inMilliseconds,
      if (reminder != null) 'reminder': reminder!,
      'actions': [for (final a in actions) a._encode()],
    };
    if (utf8.encode(jsonEncode(body)).length > 3200) {
      throw ArgumentError('Reduce the activity payload to 3200 UTF-8 bytes.');
    }
    return body;
  }
}

void _checkId(String id) {
  if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id)) {
    throw ArgumentError.value(id, 'id', 'Use 1–100 letters, digits, _ or -.');
  }
}

typedef _Json = Map<String, dynamic>;

/// A checkpoint. Persist the absolute deadline, never replay a delta.
final class LiveSnapshot {
  LiveSnapshot._(_Json body)
    : id = body['id'] as String,
      revision = body['revision'] as String,
      dismissed = body['dismissed'] == true,
      action = body['action'] as String?,
      deadline = _date(body['deadline']),
      lastInteraction = _date(body['last']),
      inactive = body['inactive'] == true,
      presented = body['presented'] == true;

  final String id;
  final String revision;
  final bool dismissed;
  final bool inactive;
  final bool presented;
  final String? action;
  final DateTime? deadline;
  final DateTime? lastInteraction;

  static DateTime? _date(Object? ms) =>
      ms == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(ms as int, isUtc: true);
}

final class LiveAvailability {
  LiveAvailability._(_Json body)
    : cards = body['cards'] == true,
      alerts = body['alerts'] == true,
      actions = body['actions'] == true,
      promotion = body['promotion'] == true;
  final bool cards;
  final bool alerts;
  final bool actions;
  final bool promotion;
}

/// Read on launch and resume. Writes use optimistic concurrency.
abstract final class FuseLiveActivities {
  static const _channel = MethodChannel('fuse_live_activities');

  static Future<_Json> _call(
    String method, [
    Map<String, Object>? args,
  ]) async =>
      jsonDecode(
            (await _channel.invokeMethod<String>(
              method,
              jsonEncode(args ?? {}),
            ))!,
          )
          as _Json;

  static Future<LiveAvailability> availability() async =>
      LiveAvailability._(await _call('availability'));

  /// Requests notification permission after a user gesture. This does not
  /// enable Live Activities or promotion in system settings.
  static Future<LiveAvailability> requestNotifications() async =>
      LiveAvailability._(await _call('requestNotifications'));

  /// Returns null when this session has no saved state.
  static Future<LiveSnapshot?> read(String id) async {
    _checkId(id);
    final body = await _call('read', {'id': id});
    return body.isEmpty ? null : LiveSnapshot._(body);
  }

  /// Creates once. Pass the checkpoint from [read] for updates and resume.
  /// A concurrent native edit throws PlatformException with code 'conflict'.
  static Future<LiveSnapshot> save(
    LiveActivity activity, {
    LiveSnapshot? previous,
  }) async {
    if (previous != null && previous.id != activity.id) {
      throw ArgumentError('Checkpoint belongs to another session.');
    }
    return LiveSnapshot._(
      await _call('save', {
        ...activity.toJson(),
        if (previous != null) 'expected': previous.revision,
      }),
    );
  }

  /// Cancels the card, pending and delivered alert, and forgets the checkpoint.
  static Future<void> end(String id) async {
    _checkId(id);
    await _call('end', {'id': id});
  }
}
