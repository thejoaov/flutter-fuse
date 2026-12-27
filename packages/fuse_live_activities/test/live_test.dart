import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_live_activities/fuse_live_activities.dart';
import 'package:fuse_live_activities/fuse_plugin.dart';
import 'package:fuse_live_activities/src/extension.dart';
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 1, 1, 10);
  final deadline = now.add(const Duration(minutes: 2));
  const extra = LiveAction.extend('extra', '+30', Duration(seconds: 30));
  const skip = LiveAction.skip('skip', 'Skip');
  LiveActivity sample({
    String id = 'tea',
    LiveBlock? layout,
    List<LiveAction> actions = const [extra, skip],
  }) => LiveActivity(
    id: id,
    title: 'Tea',
    link: Uri.parse('tea://brew'),
    deadline: deadline,
    lastInteraction: now,
    inactivity: const Duration(minutes: 10),
    actions: actions,
    layout: layout,
    reminder: 'Ready',
    compact: '80°',
  );

  test('serializes native blocks and absolute times', () {
    final activity = sample(
      layout: const LiveBlock.column([
        LiveBlock.row([
          LiveBlock.icon('cup', fallback: 'Tea'),
          LiveBlock.metric('Water', '80°'),
        ]),
        LiveBlock.subtitle('Steeping'),
        LiveBlock.progress(.5),
        LiveBlock.countdown(),
      ]),
    );
    expect(activity.hideAt, DateTime.utc(2026, 1, 1, 10, 12));
    final map = activity.toJson();
    expect(map['deadline'], deadline.millisecondsSinceEpoch);
    expect(map['custom'], false);
    expect(map['actions'], [
      {'id': 'extra', 'label': '+30', 'delta': 30000},
      {'id': 'skip', 'label': 'Skip', 'delta': 0},
    ]);
    expect(jsonEncode(map['layout']), contains('"type":"countdown"'));
  });

  test(
    'rejects broken or oversized presentations before calling native code',
    () {
      for (final invalid in [
        sample(id: '../tea'),
        sample(layout: const LiveBlock.metric(' ', '')),
        sample(
          layout: const LiveBlock.row([
            LiveBlock.row([
              LiveBlock.row([
                LiveBlock.row([LiveBlock.text('deep')]),
              ]),
            ]),
          ]),
        ),
        for (final duration in [
          Duration.zero,
          const Duration(microseconds: 10),
          const Duration(seconds: -1),
        ])
          sample(actions: [LiveAction.extend('x', 'More', duration)]),
        for (final reminder in ['  ', 'Ready'])
          LiveActivity(
            id: 'tea',
            title: 'Tea',
            link: Uri.parse('tea://a'),
            reminder: reminder,
          ),
        LiveActivity(
          id: 'tea',
          title: 'Tea',
          link: Uri.parse('tea://a'),
          compact: '',
        ),
        LiveActivity(
          id: 'tea',
          title: 'Tea',
          link: Uri.parse('tea://a'),
          inactivity: Duration.zero,
          lastInteraction: now,
        ),

        sample(actions: [skip, skip]),
        sample(actions: [extra, skip, extra]),
        sample(layout: const LiveBlock.progress(double.nan)),
        sample(layout: const LiveBlock.row([])),
        sample(layout: LiveBlock.text('🍵' * 1000)),
        LiveActivity(
          id: 'a',
          title: 'Tea',
          link: Uri.parse('tea://a'),
          actions: [skip],
        ),
      ]) {
        expect(invalid.toJson, throwsArgumentError);
      }
    },
  );

  test('a missing inactivity anchor fails consistently', () {
    final activity = LiveActivity(
      id: 'tea',
      title: 'Tea',
      link: Uri.parse('tea://a'),
      inactivity: const Duration(minutes: 1),
    );
    expect(() => activity.hideAt, throwsArgumentError);
    expect(activity.toJson, throwsArgumentError);
  });

  test(
    'permission prompt is explicit and independent of card support',
    () async {
      const channel = MethodChannel('fuse_live_activities');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => jsonEncode({
          'cards': true,
          'alerts': call.method == 'requestNotifications',
          'actions': false,
          'promotion': false,
        }),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final access = await FuseLiveActivities.availability();
      expect(access.cards, isTrue);
      expect(access.alerts, isFalse);
      expect(access.actions, isFalse);
      expect((await FuseLiveActivities.requestNotifications()).alerts, isTrue);
    },
  );

  test('cold read is repeatable and stale saves surface a conflict', () async {
    const channel = MethodChannel('fuse_live_activities');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final stored = <String, Object?>{
      'id': 'tea',
      'revision': 'r2',
      'action': 'extra',
      'deadline': deadline.millisecondsSinceEpoch + 30000,
      'dismissed': true,
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      final body = jsonDecode(call.arguments as String) as Map<String, dynamic>;
      expect(body['id'], 'tea');
      if (call.method == 'save') {
        expect(body['expected'], 'r2');
        throw PlatformException(code: 'conflict');
      }
      if (call.method == 'end') stored.clear();
      return jsonEncode(stored);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final first = (await FuseLiveActivities.read('tea'))!;
    expect(first.dismissed, isTrue);
    await expectLater(
      FuseLiveActivities.save(sample(id: 'other'), previous: first),
      throwsArgumentError,
    );
    expect(first.deadline, deadline.add(const Duration(seconds: 30)));
    expect((await FuseLiveActivities.read('tea'))!.revision, first.revision);
    await expectLater(
      FuseLiveActivities.save(sample(), previous: first),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'conflict'),
      ),
    );
    await FuseLiveActivities.end('tea');
    expect(await FuseLiveActivities.read('tea'), isNull);
  });

  test('joins the generated bundle once and preserves all five widgets', () {
    const source =
        '// Generated by fuse_widgets from the Fuse config.\n'
        'struct HomeWidgets: WidgetBundle {\n  var body: some Widget {\n'
        '    A()\n    B()\n    C()\n    D()\n    E()\n  }\n}\n';
    final once = joinWidgetBundle(source);
    expect(
      once,
      contains('E()\n    if #available(iOS 16.1, *) { FuseLiveWidget() }'),
    );
    expect(joinWidgetBundle(once), once);
    expect(
      () => joinWidgetBundle('@main struct Other {}'),
      throwsFormatException,
    );
  });

  test('prebuild validates options and registers once', () {
    final mods = ModRegistry();
    final plugin = createPlugin();
    expect(
      () => plugin(const FuseConfig(), ModRegistry(), {'ios': 'bad.kt'}),
      throwsFormatException,
    );
    for (var i = 0; i < 2; i++) {
      plugin(const FuseConfig(), mods, {'appGroup': 'group.dev.tea'});
    }
    expect(mods.finalized[FusePlatform.ios], hasLength(1));
    expect(mods.finalized[FusePlatform.android], hasLength(1));
  });
}
