import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_options_changes.dart';

void main() {
  test('read-only Options does not request a refresh', () async {
    final changes = AndroidOptionsChanges();
    expect(await changes.finish(), isFalse);
  });

  test('close waits for every in-flight write and keeps return values', () async {
    final changes = AndroidOptionsChanges();
    final first = Completer<int>();
    final second = Completer<void>();
    final a = changes.track(() => first.future);
    final b = changes.track(() => second.future);
    var finished = false;
    final closing = changes.finish().then((value) {
      finished = true;
      return value;
    });
    first.complete(42);
    expect(await a, 42);
    expect(finished, isFalse);
    second.complete();
    await b;
    expect(await closing, isTrue);
  });

  test('failure can be partial; drain settles without hiding the error', () async {
    final changes = AndroidOptionsChanges();
    final write = changes.track<void>(() async => throw StateError('write failed'));
    await expectLater(write, throwsStateError);
    expect(await changes.finish(), isTrue);
  });

  test('closed lane rejects late operations without executing them', () async {
    final changes = AndroidOptionsChanges();
    await changes.finish();
    var ran = false;
    await expectLater(changes.track(() async { ran = true; }), throwsStateError);
    expect(ran, isFalse);
  });
}
