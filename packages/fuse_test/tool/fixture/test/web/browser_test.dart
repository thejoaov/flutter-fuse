@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';

void main() => test('only in a browser', () => fail('ran on the VM'));
