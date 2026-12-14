import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Cached target metadata for proxied streams
class _ProxyTarget {
  final String remoteUrl;
  final String userAgent;
  int totalLength;
  final String mimeType;
  final DateTime createdAt;

  _ProxyTarget({
    required this.remoteUrl,
    required this.userAgent,
    required this.totalLength,
    required this.mimeType,
  }) : createdAt = DateTime.now();
}

/// Lightweight loopback HTTP proxy (running on 127.0.0.1) that translates open-ended
/// byte range requests from mpv/media_kit into bounded chunk range requests acceptable by
/// YouTube's CDN (which returns HTTP 403 Forbidden for open-ended requests on iOS streams).
class YouTubeStreamProxy {
  static final YouTubeStreamProxy _instance = YouTubeStreamProxy._();
  factory YouTubeStreamProxy() => _instance;
  YouTubeStreamProxy._();

  HttpServer? _server;
  Future<void>? _starting;
  int _port = 0;
  final Map<String, _ProxyTarget> _targets = {};
  int _counter = 0;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 5)
    ..maxConnectionsPerHost = 16;

  bool get isRunning => _server != null;

  /// Ensures the loopback HTTP server is running on 127.0.0.1
  Future<void> ensureStarted() {
    if (_server != null) return Future.value();
    return _starting ??= _bind().whenComplete(() => _starting = null);
  }

  Future<void> _bind() async {
    try {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _port = _server!.port;
      _server!.listen(_handleRequest, onError: (e) {
        // Silently ignore server listen errors
      });
    } catch (_) {
      _server = null;
      _port = 0;
    }
  }

  /// Registers a remote YouTube googlevideo URL with its required User-Agent and length,
  /// and returns a local `http://127.0.0.1:$port/stream/$id.$ext` URL that media_kit can open.
  Future<String> getProxyUrl({
    required String remoteUrl,
    required String userAgent,
    int totalLength = 0,
    String mimeType = 'video/mp4',
  }) async {
    await ensureStarted();
    if (_port == 0) throw StateError('Could not start the local media server');

    final id = (++_counter).toString();
    String ext = 'mp4';
    if (mimeType.contains('webm')) {
      ext = 'webm';
    } else if (mimeType.contains('audio')) {
      ext = 'm4a';
    }

    final cleanUrl = remoteUrl.contains('ump=1')
        ? remoteUrl.replaceAll('&ump=1', '').replaceAll('?ump=1&', '?')
        : remoteUrl;

    _targets[id] = _ProxyTarget(
      remoteUrl: cleanUrl,
      userAgent: userAgent,
      totalLength: totalLength,
      mimeType: mimeType,
    );

    // Prune stale targets older than 2 hours
    if (_targets.length > 50) {
      final now = DateTime.now();
      _targets.removeWhere(
        (_, t) => now.difference(t.createdAt).inHours >= 2,
      );
    }

    return 'http://127.0.0.1:$_port/stream/$id.$ext';
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final path = request.uri.path;
    if (!path.startsWith('/stream/')) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    // Extract target ID from /stream/<id>.<ext>
    final filename = path.substring('/stream/'.length);
    final dotIdx = filename.indexOf('.');
    final targetId = dotIdx > 0 ? filename.substring(0, dotIdx) : filename;
    final target = _targets[targetId];

    if (target == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    // Resolve totalLength if not known upfront using a 1-byte probe request
    if (target.totalLength <= 0) {
      try {
        final probeReq = await _client.getUrl(Uri.parse(target.remoteUrl));
        probeReq.headers.set(HttpHeaders.userAgentHeader, target.userAgent);
        probeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
        final probeResp = await probeReq.close().timeout(
          const Duration(seconds: 6), onTimeout: () {
            probeReq.abort();
            throw TimeoutException('Media length probe timed out');
          },
        );
        final contentRange = probeResp.headers.value(HttpHeaders.contentRangeHeader);
        if (contentRange != null && contentRange.contains('/')) {
          final totalStr = contentRange.split('/').last.trim();
          final parsed = int.tryParse(totalStr);
          if (parsed != null && parsed > 0) {
            target.totalLength = parsed;
          }
        } else if (probeResp.statusCode == HttpStatus.ok &&
            probeResp.headers.contentLength > 0) {
          target.totalLength = probeResp.headers.contentLength;
        }
        await probeResp.listen(null).cancel();
      } catch (_) {}
    }

    if (target.totalLength <= 0) {
      // Fallback: pipe upstream directly when totalLength cannot be probed
      try {
        final req = await _client.getUrl(Uri.parse(target.remoteUrl));
        req.headers.set(HttpHeaders.userAgentHeader, target.userAgent);
        final range = request.headers.value(HttpHeaders.rangeHeader);
        if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
        final upstream = await req.close().timeout(const Duration(seconds: 8));
        request.response.bufferOutput = false;
        request.response.statusCode = upstream.statusCode;
        final ct = upstream.headers.value(HttpHeaders.contentTypeHeader);
        if (ct != null) request.response.headers.set(HttpHeaders.contentTypeHeader, ct);
        final cr = upstream.headers.value(HttpHeaders.contentRangeHeader);
        if (cr != null) request.response.headers.set(HttpHeaders.contentRangeHeader, cr);
        if (upstream.headers.contentLength > 0) {
          request.response.headers.contentLength = upstream.headers.contentLength;
        }
        await upstream.pipe(request.response);
      } catch (_) {
        try {
          request.response.statusCode = HttpStatus.badGateway;
          await request.response.close();
        } catch (_) {}
      }
      return;
    }
    final total = target.totalLength;
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    int start = 0;
    int end = total - 1;

    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final parts = rangeHeader.substring(6).split('-');
      final parsedStart = int.tryParse(parts[0]);
      if (parsedStart != null) start = parsedStart;
      if (parts.length > 1 && parts[1].isNotEmpty) {
        final parsedEnd = int.tryParse(parts[1]);
        if (parsedEnd != null) end = min(total - 1, parsedEnd);
      }
    }

    final response = request.response;
    response.bufferOutput = false;
    if (start < 0 || start >= total || end < start) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      await response.close();
      return;
    }
    response.statusCode = rangeHeader == null ? HttpStatus.ok : HttpStatus.partialContent;
    response.headers.set(HttpHeaders.contentTypeHeader, target.mimeType);
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (rangeHeader != null) response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
    response.headers.contentLength = (end - start + 1);

    if (request.method == 'HEAD') {
      await response.close();
      return;
    }

    // Always use bounded range requests (512 KiB video / 64 KiB audio) rather than
    // piping open-ended `bytes=0-` requests to googlevideo.com, which prevents
    // YouTube's CDN from throttling open-ended connections or dropping them at ~60s.
    // Overlap adjacent bounded ranges so high-bitrate playback can keep reading
    // while the CDN handles the next request. Memory is bounded per local reader.
    // A 512 KiB audio read can represent over half a minute. Keep its reads
    // small so a seek can resume both tracks as soon as audio is available.
    final audio = target.mimeType.startsWith('audio/');
    final chunkSize = audio ? 64 * 1024 : 512 * 1024;
    final parallelReads = audio ? 1 : 2;
    var disconnected = false;
    response.done.then<void>((_) => disconnected = true,
        onError: (Object _) => disconnected = true);
    var current = start;
    try {
      while (current <= end && !disconnected) {
        final pending = <Future<Uint8List>>[];
        for (var i = 0; i < parallelReads && current <= end; i++) {
          final last = min(current + chunkSize - 1 - (audio ? current % chunkSize : 0), end);
          pending.add(_readChunk(target, current, last, () => disconnected));
          current = last + 1;
        }
        final chunks = await Future.wait(pending);
        if (disconnected) break;
        for (final bytes in chunks) {
          if (disconnected) break;
          response.add(bytes);
        }
        await response.flush();
      }
    } catch (_) {
      // A seek can close the downstream socket while upstream requests finish.
      // Closing a short response also signals a failed transfer to the player.
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  Future<Uint8List> _readChunk(
    _ProxyTarget target,
    int start,
    int end,
    bool Function() isCancelled,
  ) async {
    const timeout = Duration(seconds: 6);
    final data = Uint8List(end - start + 1);
    var offset = 0;
    var failures = 0;
    while (offset < data.length && !isCancelled()) {
      final first = start + offset;
      HttpClientRequest? request;
      try {
        request = await _client.getUrl(Uri.parse(target.remoteUrl));
        if (isCancelled()) {
          request.abort();
          return Uint8List(0);
        }
        request.headers.set(HttpHeaders.userAgentHeader, target.userAgent);
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$first-$end');
        final upstream = await request.close().timeout(timeout);
        if (isCancelled()) {
          await upstream.listen(null).cancel();
          return Uint8List(0);
        }
        final range = upstream.headers.value(HttpHeaders.contentRangeHeader);
        final last = range == null ? null : _rangeEnd(range, first, end, target.totalLength);
        final wholeFile = upstream.statusCode == HttpStatus.ok && first == 0 &&
            end + 1 == target.totalLength;
        if (!(upstream.statusCode == HttpStatus.partialContent && last != null) && !wholeFile) {
          await upstream.listen(null).cancel();
          throw const HttpException('Upstream returned an unexpected media range');
        }

        final limit = (last ?? end) - start + 1;
        await for (final bytes in upstream.timeout(timeout)) {
          if (isCancelled()) {
            request.abort();
            return Uint8List(0);
          }
          if (offset + bytes.length > limit) {
            offset = first - start;
            throw const HttpException('Media exceeded the advertised range');
          }
          data.setRange(offset, offset + bytes.length, bytes);
          offset += bytes.length;
        }
        if (offset < limit) throw const HttpException('Incomplete media range');
      } catch (_) {
        request?.abort();
        if (isCancelled()) return Uint8List(0);
        if (++failures >= 3) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 120 * failures));
      }
    }
    return data;
  }

  static final _contentRange = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');

  static int? _rangeEnd(String header, int start, int end, int total) {
    final match = _contentRange.firstMatch(header);
    if (match == null || int.parse(match[1]!) != start || int.parse(match[3]!) != total) {
      return null;
    }
    final last = int.parse(match[2]!);
    return last >= start && last <= end ? last : null;
  }

  /// Stops the proxy server
  Future<void> stop() async {
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
    _port = 0;
    _targets.clear();
  }
}

