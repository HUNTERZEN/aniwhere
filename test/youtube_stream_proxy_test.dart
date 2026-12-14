import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:aniwhere/features/youtube/youtube_stream_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'a seek reads consecutive ranges across a transient CDN failure',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final client = HttpClient();
      final proxy = YouTubeStreamProxy();
      addTearDown(() async {
        client.close(force: true);
        await proxy.stop();
        await upstream.close(force: true);
      });

      const chunk = 512 * 1024;
      final media = Uint8List.fromList(
        List.generate(3 * chunk, (i) => i % 251),
      );
      const start = 217;
      const end = 2 * chunk + 4095;
      var retries = 0;
      final offsets = <int>[];
      upstream.listen((request) async {
        final response = request.response;
        final range = request.headers.value(HttpHeaders.rangeHeader)!;
        final parts = range.substring(6).split('-').map(int.parse).toList();
        final first = parts[0];
        offsets.add(first);
        if (first == start + chunk && retries++ == 0) {
          response.statusCode = HttpStatus.serviceUnavailable;
        } else {
          // This server may return less than the requested bounded range.
          final last = min(first + 350000, parts[1]);
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $first-$last/${media.length}',
          );
          response.add(Uint8List.sublistView(media, first, last + 1));
        }
        await response.close();
      });

      final url = await proxy.getProxyUrl(
        remoteUrl: 'http://127.0.0.1:${upstream.port}/video',
        userAgent: 'test-player',
        totalLength: media.length,
      );
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
      final response = await request.close();
      expect(response.statusCode, HttpStatus.partialContent);
      expect(response.contentLength, end - start + 1);
      final bytes = await response.fold(
        BytesBuilder(),
        (builder, part) => builder..add(part),
      );
      expect(
        bytes.takeBytes(),
        orderedEquals(Uint8List.sublistView(media, start, end + 1)),
      );
      expect(retries, 2);
      expect(offsets, contains(start + 350001));
    },
  );
  test(
    'an audio seek starts streaming before the next range is ready',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final proxy = YouTubeStreamProxy();
      final client = HttpClient();
      final firstReceived = Completer<void>();
      addTearDown(() async {
        if (!firstReceived.isCompleted) firstReceived.complete();
        client.close(force: true);
        await proxy.stop();
        await upstream.close(force: true);
      });
      const total = 512 * 1024;
      const start = 32000;
      final rangeSizes = <int>[];
      upstream.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader)!;
        final parts = range.substring(6).split('-').map(int.parse).toList();
        rangeSizes.add(parts.last - parts.first + 1);
        if (parts.first != start) await firstReceived.future;
        final response = request.response;
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes ${parts.first}-${parts.last}/$total',
        );
        response.add(Uint8List(parts.last - parts.first + 1));
        await response.close();
      });
      final url = await proxy.getProxyUrl(
        remoteUrl: 'http://127.0.0.1:${upstream.port}/audio',
        userAgent: 'test-player',
        totalLength: total,
        mimeType: 'audio/mp4',
      );
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-');
      final response = await request.close();
      var count = 0;
      await for (final data in response) {
        count += data.length;
        if (!firstReceived.isCompleted) firstReceived.complete();
      }
      expect(count, total - start);
      expect(rangeSizes.length, greaterThan(1));
      expect(rangeSizes.reduce(max), lessThanOrEqualTo(64 * 1024));
    },
  );
}
