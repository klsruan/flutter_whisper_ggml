import 'dart:async';

import 'exceptions.dart';

/// Controls one model preparation. Resume continues the same HTTP transfer.
final class WhisperModelDownloadController {
  final _control = ModelDownloadControl();
  bool _used = false;

  bool get isPaused => _control._paused != null;
  bool get isCancelled => _control._cancelled;

  void pause() {
    if (!_control._sealed && !isCancelled) {
      _control._paused ??= Completer<void>();
    }
  }

  void resume() {
    final paused = _control._paused;
    _control._paused = null;
    paused?.complete();
  }

  void cancel() {
    if (_control._sealed || isCancelled) return;
    _control._cancelled = true;
    resume();
    _control._cancelSignal.complete();
    _control.abort?.call();
  }
}

Future<T> runControlledDownload<T>(
  WhisperModelDownloadController controller,
  Future<T> Function(ModelDownloadControl) prepare,
) async {
  if (controller._used) {
    throw StateError('Use a new controller for each model download.');
  }
  controller._used = true;
  final control = controller._control;
  try {
    await control.checkpoint();
    return await prepare(control);
  } catch (_) {
    control.throwIfCancelled();
    rethrow;
  } finally {
    control._sealed = true;
    control.abort = null;
    controller.resume();
  }
}

final class ModelDownloadControl {
  Completer<void>? _paused;
  bool _cancelled = false;
  bool _sealed = false;
  final _cancelSignal = Completer<void>();
  void Function()? abort;

  void throwIfCancelled() {
    if (_cancelled) throw const WhisperModelDownloadCancelled();
  }

  Future<void> checkpoint() async {
    while (_paused != null) {
      await _paused!.future;
    }
    throwIfCancelled();
  }

  Future<void> waitFor(Future<void> operation) =>
      Future.any([operation, _cancelSignal.future]).then((_) => checkpoint());

  Future<void> seal() async {
    await checkpoint();
    throwIfCancelled();
    _sealed = true;
  }
}

/// The model transfer was cancelled by its controller.
final class WhisperModelDownloadCancelled extends WhisperException {
  const WhisperModelDownloadCancelled() : super('Model download cancelled.');
}
