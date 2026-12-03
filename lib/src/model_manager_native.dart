import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'exceptions.dart';
import 'model_catalog.dart';
import 'model_download_controller.dart';
import 'model_manager_validation.dart';
import 'model_manager.dart'
    show WhisperModelDownloadCallback, WhisperModelDownloadProgress;

final _inFlight = <String, ({Future<String> result, bool controlled})>{};

Future<String> prepareModel(
  WhisperModel model, {
  String? directoryPath,
  bool forceDownload = false,
  WhisperModelDownloadCallback? onProgress,
  ModelDownloadControl? control,
}) async {
  validateModelMetadata(model);
  final directory = directoryPath == null
      ? Directory(
          '${(await getApplicationSupportDirectory()).path}'
          '${Platform.pathSeparator}flutter_whisper_ggml'
          '${Platform.pathSeparator}models',
        )
      : Directory(directoryPath);
  await directory.create(recursive: true);
  final target = File(
    '${directory.path}${Platform.pathSeparator}${model.fileName}',
  );
  final key = target.absolute.path;
  while (true) {
    final active = _inFlight[key];
    if (active == null) break;
    if (control == null && !active.controlled) return active.result;
    final settled = active.result.then<void>((_) {}, onError: (Object _) {});
    if (control == null) {
      await settled;
    } else {
      await control.waitFor(settled);
    }
  }

  // Reserve the target before asynchronous verification or replacement.
  final result = _prepareTarget(
    model,
    target,
    forceDownload,
    onProgress,
    control,
  );
  _inFlight[key] = (result: result, controlled: control != null);
  try {
    return await result;
  } finally {
    _inFlight.remove(key);
  }
}

Future<String> _prepareTarget(
  WhisperModel model,
  File target,
  bool forceDownload,
  WhisperModelDownloadCallback? onProgress,
  ModelDownloadControl? control,
) async {
  if (!forceDownload && await _isValidCachedModel(target, model)) {
    await control?.seal();
    onProgress?.call(
      WhisperModelDownloadProgress(
        receivedBytes: model.sizeBytes,
        totalBytes: model.sizeBytes,
      ),
    );
    return target.path;
  }
  return _download(model, target, onProgress, control);
}

Future<String> _download(
  WhisperModel model,
  File target,
  WhisperModelDownloadCallback? onProgress,
  ModelDownloadControl? control,
) async {
  final part = File(
    '${target.path}.${DateTime.now().microsecondsSinceEpoch}.part',
  );
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  RandomAccessFile? output;
  try {
    await control?.checkpoint();
    if (control != null) control.abort = () => client.close(force: true);
    final request = await client.getUrl(model.downloadUri);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'flutter_whisper_ggml/0.2.1',
    );
    final response = await request.close();
    await control?.checkpoint();
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw WhisperException(
        'Model download failed with HTTP ${response.statusCode}: '
        '${model.downloadUri}',
      );
    }
    if (response.contentLength >= 0 &&
        response.contentLength != model.sizeBytes) {
      throw WhisperException(
        'Unexpected model size from the server: ${response.contentLength} '
        'bytes (expected ${model.sizeBytes}).',
      );
    }

    var received = 0;
    Digest? digest;
    final digestOutput = ChunkedConversionSink<Digest>.withCallback((values) {
      digest = values.single;
    });
    final digestInput = sha256.startChunkedConversion(digestOutput);
    final progressClock = Stopwatch()..start();
    output = await part.open(mode: FileMode.write);
    onProgress?.call(
      WhisperModelDownloadProgress(
        receivedBytes: 0,
        totalBytes: model.sizeBytes,
      ),
    );

    await for (final chunk in response) {
      await control?.checkpoint();
      received += chunk.length;
      if (received > model.sizeBytes) {
        throw const WhisperException(
          'Model download is larger than the expected file.',
        );
      }
      digestInput.add(chunk);
      await output.writeFrom(chunk);
      if (progressClock.elapsedMilliseconds >= 100 ||
          received == model.sizeBytes) {
        progressClock.reset();
        onProgress?.call(
          WhisperModelDownloadProgress(
            receivedBytes: received,
            totalBytes: model.sizeBytes,
          ),
        );
      }
    }
    digestInput.close();
    await output.flush();
    await output.close();
    output = null;

    if (received != model.sizeBytes) {
      throw WhisperException(
        'Incomplete model download: $received of ${model.sizeBytes} bytes.',
      );
    }
    if (digest.toString().toLowerCase() != model.sha256.toLowerCase()) {
      throw const WhisperException(
        'The downloaded model failed SHA-256 verification.',
      );
    }

    await control?.seal();
    await part.rename(target.path);
    await File(
      '${target.path}.sha256',
    ).writeAsString(model.sha256, flush: true);
    onProgress?.call(
      WhisperModelDownloadProgress(
        receivedBytes: model.sizeBytes,
        totalBytes: model.sizeBytes,
      ),
    );
    return target.path;
  } on WhisperException {
    rethrow;
  } catch (error) {
    throw WhisperException('Could not download ${model.id}: $error');
  } finally {
    if (control != null) control.abort = null;
    client.close(force: true);
    if (output != null) await output.close();
    if (await part.exists()) await part.delete();
  }
}

Future<bool> _isValidCachedModel(File file, WhisperModel model) async {
  if (!await file.exists() || await file.length() != model.sizeBytes) {
    return false;
  }
  final marker = File('${file.path}.sha256');
  if (await marker.exists() &&
      (await marker.readAsString()).trim().toLowerCase() ==
          model.sha256.toLowerCase()) {
    return true;
  }

  Digest? digest;
  final digestOutput = ChunkedConversionSink<Digest>.withCallback((values) {
    digest = values.single;
  });
  final digestInput = sha256.startChunkedConversion(digestOutput);
  await for (final chunk in file.openRead()) {
    digestInput.add(chunk);
  }
  digestInput.close();
  if (digest.toString().toLowerCase() != model.sha256.toLowerCase()) {
    return false;
  }
  await marker.writeAsString(model.sha256, flush: true);
  return true;
}
