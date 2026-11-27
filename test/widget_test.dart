import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:aniwhere/main.dart';
import 'package:aniwhere/features/youtube/youtube_screen.dart';
import 'package:aniwhere/features/youtube/youtube_service.dart';

class _HomeFeed extends Fake implements YouTubeService {
  @override
  bool get isSignedIn => false;

  @override
  Future<List<YouTubeVideoItem>> getCategoryFeed(String category) async => [];
}

void main() {
  testWidgets('App launches successfully', (WidgetTester tester) async {
    // Build our app and trigger a frame.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [youtubeServiceProvider.overrideWithValue(_HomeFeed())],
        child: const AniwhereApp(),
      ),
    );

    // Verify the app renders
    expect(find.byType(AniwhereApp), findsOneWidget);
    expect(find.text('Library'), findsWidgets);
  });
}
