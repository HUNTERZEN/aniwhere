import 'package:aniwhere/core/services/settings_storage.dart';
import 'package:aniwhere/features/youtube/youtube_account_controls.dart';
import 'package:aniwhere/features/youtube/youtube_screen.dart';
import 'package:aniwhere/features/youtube/youtube_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Account extends Fake implements YouTubeService {
  bool subscribed = true;
  String? submitted;

  @override
  Future<({String channelId, bool subscribed})?> subscriptionFor(String videoId) async =>
      (channelId: 'UCowner', subscribed: subscribed);

  @override
  Future<void> setSubscription(String channelId, bool subscribed) async {
    expect(channelId, 'UCowner');
    this.subscribed = subscribed;
  }

  @override
  Future<void> postComment(String params, String text) async {
    expect(params, 'video-comment-token');
    submitted = text;
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({'ytm_cookie': 'test-session'});
    await SettingsStorage.init();
  });

  test('subscription lookup uses only the video owner', () {
    final response = {
      'related': {'subscribeButtonRenderer': {'channelId': 'UCanother', 'subscribed': false}},
      'videoSecondaryInfoRenderer': {
        'owner': {'videoOwnerRenderer': {'navigationEndpoint': {'browseEndpoint': {'browseId': 'UCowner'}}}},
        'subscribeButton': {'subscribeButtonRenderer': {'channelId': 'UCowner', 'subscribed': true}},
      },
    };
    expect(YouTubeService.ownerSubscription(response), (channelId: 'UCowner', subscribed: true));
    expect(YouTubeService.ownerSubscription({'suggestions': response['related']}), isNull);
  });

  testWidgets('existing subscription is shown before a user changes it', (tester) async {
    final api = _Account();
    await tester.pumpWidget(ProviderScope(overrides: [youtubeServiceProvider.overrideWithValue(api)],
      child: const MaterialApp(home: Scaffold(body: YouTubeSubscriptionButton(videoId: 'video')))));
    await tester.pumpAndSettle();
    expect(find.text('Subscribed'), findsOneWidget);
    await tester.tap(find.text('Subscribed'));
    await tester.pumpAndSettle();
    expect(api.subscribed, false);
    expect(find.text('Subscribe'), findsOneWidget);
  });

  testWidgets('only an explicit post submits the typed comment', (tester) async {
    final api = _Account();
    await tester.pumpWidget(ProviderScope(overrides: [youtubeServiceProvider.overrideWithValue(api)],
      child: MaterialApp(home: Builder(builder: (context) => Scaffold(body: TextButton(
        child: const Text('Comments'), onPressed: () => showModalBottomSheet<void>(
          context: context, builder: (_) => YouTubeCommentComposer(videoId: 'video',
            params: 'video-comment-token', onPosted: () async {}),
        ),
      ))))));
    await tester.tap(find.text('Comments'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'A test draft');
    expect(api.submitted, isNull);
    await tester.tap(find.text('Post comment'));
    await tester.pumpAndSettle();
    expect(api.submitted, 'A test draft');
  });
}
