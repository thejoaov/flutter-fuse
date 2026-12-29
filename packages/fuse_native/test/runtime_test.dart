import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuse_native/runtime.dart';

const _both = {TargetPlatform.android, TargetPlatform.iOS};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  testWidgets(
    'a failed native route reports a local creation error and can retry',
    (t) async {
      var attempts = 0;
      final errors = <Object>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'create') {
          if (++attempts == 1) throw PlatformException(code: 'missing-view');
          final args = call.arguments as Map<Object?, Object?>;
          messenger.setMockMethodCallHandler(
            MethodChannel('fuse/Probe/${args['id']}'),
            (call) async => null,
          );
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      Widget create() => Directionality(
        textDirection: TextDirection.ltr,
        child: NativeViewHost(
          key: UniqueKey(),
          name: 'Probe',
          platforms: _both,
          properties: const {},
          onEvent: (_, _) {},
          onError: errors.add,
        ),
      );
      await t.pumpWidget(create());
      await t.pumpAndSettle();
      expect(errors.single, isA<PlatformException>());
      await t.pumpWidget(create());
      await t.pumpAndSettle();
      expect(attempts, 2);
      expect(errors, hasLength(1));
    },
    variant: TargetPlatformVariant(_both),
  );

  group('a module', () {
    const channel = MethodChannel('fuse/Battery');
    const native = NativeChannel('Battery', platforms: _both);
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('sends the arguments by name and returns the result', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'level');
        expect(call.arguments, {'scale': 100});
        return 42;
      });
      expect(await native.invoke('level', {'scale': 100}), 42);
    });

    test('keeps errors of the native side', () {
      messenger.setMockMethodCallHandler(
        channel,
        (call) => throw PlatformException(code: 'Broken', message: 'why'),
      );
      expect(
        native.invoke('level'),
        throwsA(
          isA<PlatformException>().having((e) => e.message, 'message', 'why'),
        ),
      );
    });

    test('says how to add missing native code', () {
      expect(
        native.invoke('level'),
        throwsA(
          isA<MissingPluginException>().having(
            (error) => error.message,
            'message',
            contains('Run fuse prebuild'),
          ),
        ),
      );
    });

    test('refuses a platform without native code', () {
      // Tests run as Android.
      const native = NativeChannel('Battery', platforms: {TargetPlatform.iOS});
      expect(native.invoke('level'), throwsUnsupportedError);
    });
  });

  testWidgets(
    'a view sends its properties, their changes, and receives events',
    (tester) async {
      final updates = <Object?>[];
      final events = <Object?>[];
      Map<Object?, Object?>? created;
      late MethodChannel view;
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'create') {
          created = call.arguments as Map<Object?, Object?>;
          view = MethodChannel('fuse/Player/${created!['id']}');
          messenger.setMockMethodCallHandler(view, (call) async {
            updates.add(call.arguments);
            return null;
          });
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      Widget player(String title, List<int> marks) => Directionality(
        textDirection: TextDirection.ltr,
        child: NativeViewHost(
          name: 'Player',
          platforms: _both,
          properties: {'title': title, 'marks': marks},
          onEvent: (event, arguments) => events.add((event, arguments['at'])),
        ),
      );

      await tester.pumpWidget(player('One', [1, 2]));
      await tester.pumpAndSettle();
      expect(created!['viewType'], 'fuse/Player');
      expect(updates, [
        {
          'title': 'One',
          'marks': [1, 2],
        },
      ]);

      // Equal lists are not a change.
      await tester.pumpWidget(player('One', [1, 2]));
      expect(updates, hasLength(1));
      await tester.pumpWidget(player('Two', [1, 2]));
      expect(updates, hasLength(2));

      await messenger.handlePlatformMessage(
        view.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onEnded', {'at': 3}),
        ),
        (_) {},
      );
      expect(events, [('onEnded', 3)]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
