import 'dart:js_interop';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'demo.native.dart';

@JS('eval')
external JSAny? _eval(String source);

class Vault implements VaultSpec {
  int _total = 0;

  @override
  Future<int> add(int value, {int times = 1}) async => _total += value * times;

  @override
  Future<Map<String, Uint8List>?> open(
    List<String> names, [
    String? hint,
  ]) async =>
      hint == null
          ? null
          : {
            for (final name in names) name: Uint8List.fromList(hint.codeUnits),
          };

  @override
  Future<void> lock() async =>
      throw PlatformException(code: 'Locked', message: 'Try later.');

  @override
  Future<void> throwList() async => throw <String>['failure'];

  @override
  Future<String> host(String address) async {
    final _Url url;
    try {
      url = _Url(address);
    } catch (_) {
      throw PlatformException(code: 'InvalidAddress');
    }
    return url.host;
  }

  @override
  Future<void> browserFailure({required bool later}) async {
    const error = "new DOMException('Not now.', 'NotAllowedError')";
    if (!later) _eval('(() => { throw $error; })()');
    await reject(error);
  }

  @override
  Future<void> reject(String source) =>
      (_eval('Promise.reject($source)')! as JSPromise).toDart;
}

class Sensor implements SensorSpec {
  @override
  Future<bool> isSupported() async => true;

  @override
  Future<bool> kIsWeb() async => true;

  @override
  Future<String> read({
    required bool kIsWeb,
    int? defaultTargetPlatform,
  }) async => 'web';
}

@JS('URL')
extension type _Url._(JSObject _) implements JSObject {
  external _Url(String address);
  external String get host;
}

class WebModule implements WebModuleSpec {
  WebModule() {
    _eval("(() => { throw new SyntaxError('Broken.'); })()");
  }

  @override
  Future<void> run() async {}
}

/* There is no /* nested */ class Radio here. */

class Badge extends StatelessWidget {
  const Badge({super.key, required this.context, this.count, this.onTapped});

  final String context;
  final int? count;
  final void Function(int count)? onTapped;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => onTapped?.call(count ?? 0),
    child: Text('${this.context} $count'),
  );
}
