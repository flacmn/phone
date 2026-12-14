/// Copying received files with iOS's background downloader (the plugin's Copier.swift), so a copy from a computer or
/// a Deck carries on with flacmn in the background or closed and the phone locked (owner's approved "copying with
/// the app closed or the phone locked"). iOS fills each file's hidden ".part"; receive.dart checks its SHA-256 and
/// renames it, as for a part it fetched itself. Not for streaming: a streamed song plays from its part as it grows,
/// which iOS's downloader doesn't write until the file is whole.
library;

import 'dart:async';

import 'package:flacmn_audio/flacmn_audio.dart';

/// One file for the downloader. [id] is its part's path: one fetch per part.
class CopyJob {
  const CopyJob({required this.part, required this.url, this.headers = const {}, this.from = 0, this.pin});
  final String part;
  final Uri url;
  final Map<String, String> headers;
  final int from;                    // bytes of the part already there: asked for with Range
  final String? pin;                 // a Deck away from home: its certificate's SHA-256

  String get id => part;

  Map<String, Object?> toMap() => {'id': id, 'url': '$url', 'headers': headers, 'part': part, 'from': from,
      if (pin != null) 'pin': pin};
}

/// A fetch that didn't end whole: the computer's answer ([status], [message] its body) or the connection's.
class CopyFailed implements Exception {
  const CopyFailed({this.status, this.message = '', this.cancelled = false});
  final int? status;
  final String message;
  final bool cancelled;

  @override
  String toString() => 'CopyFailed($status, $message)';
}

/// The native side, apart so the tests can stand in for it.
abstract class CopyPort {
  Stream<Map<Object?, Object?>> get events;
  Future<Map<Object?, Object?>> queue(List<Map<String, Object?>> jobs, {String label = ''});
  Future<void> take(List<String> ids);
  Future<void> cancel([List<String>? ids]);
}

class PluginCopyPort implements CopyPort {
  final _a = FlacmnAudio.instance;
  @override
  Stream<Map<Object?, Object?>> get events => _a.copyEvents;
  @override
  Future<Map<Object?, Object?>> queue(List<Map<String, Object?>> jobs, {String label = ''}) =>
      _a.copyQueue(jobs, label: label);
  @override
  Future<void> take(List<String> ids) => _a.copyTake(ids);
  @override
  Future<void> cancel([List<String>? ids]) => _a.copyCancel(ids);
}

class BackgroundCopy {
  BackgroundCopy(this.port) {
    _sub = port.events.listen(_event);
  }

  final CopyPort port;
  late final StreamSubscription<Map<Object?, Object?>> _sub;
  final _waiting = <String, ({Completer<void> done, void Function(int)? progress})>{};
  final _early = <String, Map<Object?, Object?>>{};   // outcomes of files no one waits for yet
  static var poll = const Duration(milliseconds: 250);  // how often a fetch looks whether it was stopped

  /// Hand [jobs] over to carry on by themselves, before they're waited for one by one ([fetch]): the whole copy,
  /// so what's left goes on while the app is suspended. [label] names the computer in the notification.
  Future<void> queue(List<CopyJob> jobs, {String label = ''}) async {
    if (jobs.isEmpty) return;
    _states(await port.queue([for (final j in jobs) j.toMap()], label: label));
  }

  void _states(Map<Object?, Object?> states) {
    final kept = <String>[];
    states.forEach((id, s) {
      if (s is Map) {
        kept.add('$id');
        _outcome('$id', s);
      }
    });
    if (kept.isNotEmpty) unawaited(port.take(kept));
  }

  /// Fetch [job]'s file into its part (queued now, or already, or already come), reporting the part's size as it
  /// grows. Throws [CopyFailed]; a stop asked by [cancelled] cancels the fetch and throws it with `cancelled`.
  Future<void> fetch(CopyJob job, {void Function(int got)? progress, bool Function()? cancelled,
      String label = ''}) async {
    final done = Completer<void>();
    _waiting[job.id] = (done: done, progress: progress);
    Timer? watch;
    try {
      final early = _early.remove(job.id);
      if (early != null) {
        _outcome(job.id, early);
      } else {
        _states(await port.queue([job.toMap()], label: label));
      }
      if (cancelled != null) {
        watch = Timer.periodic(poll, (_) {
          if (!cancelled() || done.isCompleted) return;
          unawaited(port.cancel([job.id]));
          done.completeError(const CopyFailed(message: 'Stopped', cancelled: true));
        });
      }
      await done.future;
    } finally {
      watch?.cancel();
      if (identical(_waiting[job.id]?.done, done)) _waiting.remove(job.id);
    }
  }

  /// Stop every fetch handed over (Stop on Receive, or a computer that forgot this phone).
  Future<void> cancelAll() async {
    _early.clear();
    await port.cancel();
  }

  void _event(Map<Object?, Object?> e) {
    final id = '${e['id']}';
    if (e['event'] == 'progress') {
      _waiting[id]?.progress?.call((e['got'] as num?)?.toInt() ?? 0);
      return;
    }
    unawaited(port.take([id]));
    _outcome(id, e);
  }

  void _outcome(String id, Map<Object?, Object?> o) {
    final w = _waiting[id];
    if (w == null) {
      _early[id] = o;
      return;
    }
    if (w.done.isCompleted) return;
    if (o['event'] == 'done') {
      w.done.complete();
    } else {
      w.done.completeError(CopyFailed(status: (o['status'] as num?)?.toInt(), message: '${o['message'] ?? ''}',
          cancelled: o['cancelled'] == true));
    }
  }

  Future<void> close() => _sub.cancel();
}
