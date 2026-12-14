import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/services/settings_storage.dart';
import 'youtube_service.dart';

const _storageKey = 'downloaded_youtube_videos';
const _nativeChannel = MethodChannel('com.aniwhere/native');

/// Persisted metadata for an offline downloaded YouTube video (up to 4K UHD).
class DownloadedYouTubeVideo {
  final String videoId;
  final String title;
  final String channelName;
  final String thumbnailUrl;
  final String qualityLabel;
  final String filePath;
  final String? audioPath;
  final int fileSizeBytes;
  final DateTime downloadedAt;

  const DownloadedYouTubeVideo({
    required this.videoId,
    required this.title,
    required this.channelName,
    required this.thumbnailUrl,
    required this.qualityLabel,
    required this.filePath,
    this.audioPath,
    required this.fileSizeBytes,
    required this.downloadedAt,
  });

  bool get existsOnDisk => File(filePath).existsSync();

  String get formattedSize {
    if (fileSizeBytes <= 0) return '0 MB';
    final mb = fileSizeBytes / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(2)} GB';
    }
    return '${mb.toStringAsFixed(1)} MB';
  }

  YouTubeVideoItem toVideoItem() => YouTubeVideoItem(
        videoId: videoId,
        title: title,
        channelName: channelName,
        thumbnailUrl: thumbnailUrl,
        durationText: qualityLabel,
        viewCountText: formattedSize,
        publishedTimeText: 'Offline',
      );

  Map<String, dynamic> toJson() => {
        'videoId': videoId,
        'title': title,
        'channelName': channelName,
        'thumbnailUrl': thumbnailUrl,
        'qualityLabel': qualityLabel,
        'filePath': filePath,
        'audioPath': audioPath,
        'fileSizeBytes': fileSizeBytes,
        'downloadedAt': downloadedAt.toIso8601String(),
      };

  factory DownloadedYouTubeVideo.fromJson(Map<String, dynamic> json) {
    return DownloadedYouTubeVideo(
      videoId: json['videoId']?.toString() ?? '',
      title: json['title']?.toString() ?? 'YouTube Video',
      channelName: json['channelName']?.toString() ?? 'YouTube',
      thumbnailUrl: json['thumbnailUrl']?.toString() ?? '',
      qualityLabel: json['qualityLabel']?.toString() ?? 'HD',
      filePath: json['filePath']?.toString() ?? '',
      audioPath: json['audioPath']?.toString(),
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt() ?? 0,
      downloadedAt: DateTime.tryParse(json['downloadedAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class YouTubeDownloadsState {
  final List<DownloadedYouTubeVideo> videos;
  final Map<String, double> progressByVideoId;
  final Map<String, String> statusByVideoId;

  const YouTubeDownloadsState({
    this.videos = const [],
    this.progressByVideoId = const {},
    this.statusByVideoId = const {},
  });

  DownloadedYouTubeVideo? findById(String videoId) {
    for (final v in videos) {
      if (v.videoId == videoId && v.existsOnDisk) return v;
    }
    return null;
  }

  bool isDownloading(String videoId) => progressByVideoId.containsKey(videoId);

  YouTubeDownloadsState copyWith({
    List<DownloadedYouTubeVideo>? videos,
    Map<String, double>? progressByVideoId,
    Map<String, String>? statusByVideoId,
  }) {
    return YouTubeDownloadsState(
      videos: videos ?? this.videos,
      progressByVideoId: progressByVideoId ?? this.progressByVideoId,
      statusByVideoId: statusByVideoId ?? this.statusByVideoId,
    );
  }
}

class YouTubeDownloadNotifier extends StateNotifier<YouTubeDownloadsState> {
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 15),
    ),
  );

  YouTubeDownloadNotifier() : super(const YouTubeDownloadsState()) {
    _load();
  }

  void _load() {
    try {
      final raw = SettingsStorage.getString(_storageKey);
      if (raw.isEmpty) return;
      final list = jsonDecode(raw) as List<dynamic>;
      final parsed = list
          .whereType<Map<String, dynamic>>()
          .map(DownloadedYouTubeVideo.fromJson)
          .where((v) => v.videoId.isNotEmpty && v.existsOnDisk)
          .toList();
      state = state.copyWith(videos: parsed);
    } catch (_) {}
  }

  Future<void> _save(List<DownloadedYouTubeVideo> list) async {
    try {
      await SettingsStorage.setString(
        _storageKey,
        jsonEncode(list.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  void _setProgress(String videoId, double progress, String status) {
    state = state.copyWith(
      progressByVideoId: {...state.progressByVideoId, videoId: progress},
      statusByVideoId: {...state.statusByVideoId, videoId: status},
    );
  }

  void _clearProgress(String videoId) {
    final p = {...state.progressByVideoId}..remove(videoId);
    final s = {...state.statusByVideoId}..remove(videoId);
    state = state.copyWith(progressByVideoId: p, statusByVideoId: s);
  }

  Future<Directory> _downloadsDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/youtube_downloads');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Downloads [video] at [quality] (supporting up to 2160p 4K UHD) and muxes
  /// separate video+audio streams into a single playable file when supported.
  Future<void> downloadVideo({
    required YouTubeVideoItem video,
    required YouTubeQualityStream quality,
    String? resolvedTitle,
    String? resolvedChannel,
  }) async {
    final id = video.videoId;
    if (state.isDownloading(id)) return;

    final dir = await _downloadsDir();
    final safeTag = quality.label.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
    final hasAudio = quality.audioUrl != null && quality.audioUrl!.isNotEmpty;
    final videoTmpPath = '${dir.path}/${id}_${safeTag}_v.tmp';
    final audioTmpPath = '${dir.path}/${id}_${safeTag}_a.tmp';
    final finalMp4Path = '${dir.path}/${id}_$safeTag.mp4';
    final finalWebmPath = '${dir.path}/${id}_$safeTag.webm';

    _setProgress(id, 0.02, 'Starting ${quality.label} download...');
    try {
      await _dio.download(
        quality.videoUrl,
        videoTmpPath,
        options: Options(headers: {'User-Agent': quality.userAgent}),
        onReceiveProgress: (received, total) {
          final frac = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.3;
          final overall = hasAudio ? frac * 0.72 : frac;
          _setProgress(
            id,
            overall,
            'Downloading ${quality.label} (${(overall * 100).round()}%)',
          );
        },
      );

      String outPath = finalMp4Path;
      String? extraAudioPath;

      if (hasAudio) {
        _setProgress(id, 0.75, 'Downloading audio...');
        await _dio.download(
          quality.audioUrl!,
          audioTmpPath,
          options: Options(headers: {'User-Agent': quality.userAgent}),
          onReceiveProgress: (received, total) {
            final frac = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.5;
            final overall = 0.75 + frac * 0.18;
            _setProgress(
              id,
              overall,
              'Downloading audio (${(overall * 100).round()}%)',
            );
          },
        );

        _setProgress(id, 0.95, 'Merging ${quality.label}...');
        bool muxed = false;
        if (Platform.isAndroid) {
          try {
            final isWebm = quality.videoUrl.contains('mime=video%2Fwebm') ||
                quality.videoUrl.contains('mime=video/webm');
            final target = isWebm ? finalWebmPath : finalMp4Path;
            muxed = await _nativeChannel.invokeMethod<bool>('muxVideoAudio', {
                  'videoPath': videoTmpPath,
                  'audioPath': audioTmpPath,
                  'outputPath': target,
                  'useWebm': isWebm,
                }) ??
                false;
            if (muxed && File(target).existsSync()) {
              outPath = target;
            }
          } catch (_) {
            muxed = false;
          }
        }

        if (muxed) {
          try {
            if (File(videoTmpPath).existsSync()) await File(videoTmpPath).delete();
            if (File(audioTmpPath).existsSync()) await File(audioTmpPath).delete();
          } catch (_) {}
        } else {
          // Fallback: keep separate video + audio files for synced media_kit playback
          final vDest = File(finalMp4Path);
          if (vDest.existsSync()) await vDest.delete();
          await File(videoTmpPath).rename(finalMp4Path);
          final aDestPath = '${dir.path}/${id}_${safeTag}_audio.m4a';
          if (File(aDestPath).existsSync()) await File(aDestPath).delete();
          await File(audioTmpPath).rename(aDestPath);
          outPath = finalMp4Path;
          extraAudioPath = aDestPath;
        }
      } else {
        if (File(finalMp4Path).existsSync()) await File(finalMp4Path).delete();
        await File(videoTmpPath).rename(finalMp4Path);
      }

      final size = File(outPath).existsSync() ? File(outPath).lengthSync() : 0;
      final item = DownloadedYouTubeVideo(
        videoId: id,
        title: (resolvedTitle != null && resolvedTitle.isNotEmpty)
            ? resolvedTitle
            : video.title,
        channelName: (resolvedChannel != null && resolvedChannel.isNotEmpty)
            ? resolvedChannel
            : video.channelName,
        thumbnailUrl: video.thumbnailUrl,
        qualityLabel: quality.label,
        filePath: outPath,
        audioPath: extraAudioPath,
        fileSizeBytes: size,
        downloadedAt: DateTime.now(),
      );

      final updated = [
        item,
        ...state.videos.where((v) => v.videoId != id),
      ];
      state = state.copyWith(videos: updated);
      await _save(updated);
      _clearProgress(id);
    } catch (e) {
      try {
        if (File(videoTmpPath).existsSync()) await File(videoTmpPath).delete();
        if (File(audioTmpPath).existsSync()) await File(audioTmpPath).delete();
      } catch (_) {}
      _clearProgress(id);
      rethrow;
    }
  }

  Future<void> deleteDownload(String videoId) async {
    final existing = state.videos.where((v) => v.videoId == videoId).toList();
    for (final v in existing) {
      try {
        if (File(v.filePath).existsSync()) await File(v.filePath).delete();
        if (v.audioPath != null && File(v.audioPath!).existsSync()) {
          await File(v.audioPath!).delete();
        }
      } catch (_) {}
    }
    final updated = state.videos.where((v) => v.videoId != videoId).toList();
    state = state.copyWith(videos: updated);
    await _save(updated);
  }
}

final youtubeDownloadsProvider =
    StateNotifierProvider<YouTubeDownloadNotifier, YouTubeDownloadsState>(
  (ref) => YouTubeDownloadNotifier(),
);
