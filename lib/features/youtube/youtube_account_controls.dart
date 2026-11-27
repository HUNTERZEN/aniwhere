import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../auth/auth_service.dart';
import '../auth/sign_in_screen.dart';
import 'youtube_screen.dart' show youtubeServiceProvider;

final _subscription = FutureProvider.autoDispose.family<({String channelId, bool subscribed})?, String>((ref, id) {
  ref.watch(ytMusicAuthProvider.select((auth) => auth.cookie));
  return ref.watch(youtubeServiceProvider).subscriptionFor(id);
});

Future<void> _openWatchPage(BuildContext context, String id, String title) async {
  final uri = Uri.https('m.youtube.com', '/watch', {'v': id});
  if (!Platform.isAndroid && !Platform.isIOS) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
    return;
  }
  final controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..loadRequest(uri);
  await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(child: WebViewWidget(controller: controller)),
    ),
  ));
}

class YouTubeSubscriptionButton extends ConsumerStatefulWidget {
  const YouTubeSubscriptionButton({super.key, required this.videoId});
  final String videoId;

  @override
  ConsumerState<YouTubeSubscriptionButton> createState() => _SubscriptionButtonState();
}

class _SubscriptionButtonState extends ConsumerState<YouTubeSubscriptionButton> {
  bool busy = false;

  @override
  Widget build(BuildContext context) {
    final provider = _subscription(widget.videoId);
    final lookup = ref.watch(provider);
    final current = lookup.valueOrNull;
    final signedIn = ref.watch(ytMusicAuthProvider.select((a) => a.isSignedIn));
    return FilledButton.tonal(
      onPressed: busy || lookup.isLoading ? null : () async {
        final messenger = ScaffoldMessenger.of(context);
        setState(() => busy = true);
        try {
          if (!signedIn) {
            await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
              builder: (_) => const YtMusicSignInScreen(),
            ));
          } else if (current == null) {
            await _openWatchPage(context, widget.videoId, 'Channel subscription');
          } else {
            await ref.read(youtubeServiceProvider).setSubscription(current.channelId, !current.subscribed);
          }
          if (!mounted) return;
          ref.invalidate(_subscription);
          final confirmed = await ref.read(provider.future);
          if (current != null && confirmed?.subscribed != !current.subscribed) {
            messenger.showSnackBar(const SnackBar(content: Text('YouTube did not confirm the subscription change.')));
          }
        } catch (_) {
          if (mounted) {
            ref.invalidate(provider);
            messenger.showSnackBar(SnackBar(
              content: const Text('Could not confirm your subscription on YouTube.'),
              action: SnackBarAction(label: 'Open YouTube', onPressed: () async {
                if (!mounted) return;
                await _openWatchPage(context, widget.videoId, 'Channel subscription');
                if (mounted) ref.invalidate(provider);
              }),
            ));
          }
        } finally {
          if (mounted) setState(() => busy = false);
        }
      },
      child: Text(busy || lookup.isLoading ? 'Checking…' : !signedIn ? 'Sign in'
          : current == null ? 'Subscription' : current.subscribed ? 'Subscribed' : 'Subscribe'),
    );
  }
}

class YouTubeCommentComposer extends ConsumerStatefulWidget {
  const YouTubeCommentComposer({super.key, required this.videoId, required this.params, required this.onPosted});
  final String videoId;
  final String? params;
  final Future<void> Function() onPosted;

  @override
  ConsumerState<YouTubeCommentComposer> createState() => _CommentComposerState();
}

class _CommentComposerState extends ConsumerState<YouTubeCommentComposer> {
  final draft = TextEditingController();
  bool posting = false;
  String? error;

  @override
  void dispose() {
    draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(ytMusicAuthProvider.select((a) => a.isSignedIn));
    if (!signedIn || widget.params == null) {
      return TextButton.icon(
        icon: const Icon(Icons.add_comment_outlined),
        label: Text(signedIn ? 'Comment on YouTube' : 'Sign in to comment'),
        onPressed: () async {
          if (!signedIn) {
            await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
              builder: (_) => const YtMusicSignInScreen(),
            ));
          } else {
            await _openWatchPage(context, widget.videoId, 'Video comments');
            if (mounted) await widget.onPosted();
          }
        },
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 8),
      child: Column(children: [
        TextField(
          controller: draft,
          minLines: 1,
          maxLines: 4,
          enabled: !posting,
          decoration: InputDecoration(labelText: 'Add a comment', errorText: error),
        ),
        Align(alignment: Alignment.centerRight, child: TextButton(
          onPressed: posting ? null : () async {
            if (draft.text.trim().isEmpty) return;
            setState(() { posting = true; error = null; });
            try {
              await ref.read(youtubeServiceProvider).postComment(widget.params!, draft.text);
            } catch (_) {
              if (mounted) setState(() {
                posting = false;
                error = 'Post unconfirmed. Check YouTube before retrying.';
              });
              return;
            }
            if (!mounted) return;
            final refresh = widget.onPosted;
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Comment posted.')));
            Navigator.pop(context);
            await refresh();
          },
          child: Text(posting ? 'Posting…' : 'Post comment'),
        )),
      ]),
    );
  }
}
