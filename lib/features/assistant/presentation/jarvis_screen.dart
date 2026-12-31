import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../../domain/models/ai_model_defaults.dart';
import '../../../domain/models/app_settings.dart';
import '../../../domain/services/key_store_errors.dart';
import '../application/ai_settings.dart';
import '../application/assistant_actions.dart';
import '../application/chat_controller.dart';
import 'chat_message.dart';
import 'consent_dialog.dart';

/// The JARVIS page: a streamed chat with Claude through the person's own
/// key. With AI off, paused over billing or without a key, it says so and
/// links to Settings › AI; the key is never shown or asked for here.
class JarvisScreen extends ConsumerWidget {
  const JarvisScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final key = ref.watch(hasSavedKeyProvider);
    final conversation = ref.watch(currentConversationProvider);
    final busy = ref.watch(chatControllerProvider.select((s) => s.busy));
    final ready = settings.aiEnabled && key.value == true;
    final current = conversation.value;
    final model = AiModelDefaults.resolve(settings.aiModelId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: 'JARVIS',
          info:
              'Chat with JARVIS, powered by Claude through your own Anthropic '
              'key. Enter sends, Shift+Enter starts a new line, Esc stops an '
              "answer. JARVIS can't see your tasks, notes or calendar yet. "
              'Every message counts toward your monthly AI limit in Settings '
              '› AI. Conversations stay on this computer until you delete '
              'them.',
          actions: [
            if (ready)
              Tooltip(
                message: 'The model JARVIS uses. Change it in Settings › AI.',
                child: Pill(key: const Key('jarvis-model'), label: model.name),
              ),
            if (ready)
              Tooltip(
                message: 'Start a new conversation',
                child: OutlinedButton.icon(
                  key: const Key('jarvis-new'),
                  onPressed: busy
                      ? null
                      : () => AssistantActions.of(context).newConversation(),
                  icon: const Icon(Icons.add_comment_rounded, size: 18),
                  label: const Text('New'),
                ),
              ),
            if (ready && current != null)
              GlassIconButton(
                key: const Key('jarvis-delete'),
                icon: Icons.delete_outline_rounded,
                tooltip: 'Delete this conversation',
                onPressed: busy ? null : () => _delete(context, current),
              ),
          ],
        ),
        Expanded(child: _body(context, ref, settings, key, conversation)),
      ],
    );
  }

  Future<void> _delete(BuildContext context, AiConversation c) async {
    final yes = await confirmAction(
      context,
      title: 'Delete this conversation?',
      message:
          'Its messages are deleted from this computer for good; they '
          "don't go to the Archive.",
    );
    if (!yes || !context.mounted) return;
    await AssistantActions.of(context).deleteConversation(c.id);
  }

  Widget _body(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
    AsyncValue<bool> key,
    AsyncValue<AiConversation?> conversation,
  ) {
    Widget toSettings(String label) => FilledButton.icon(
      key: const Key('jarvis-open-settings'),
      autofocus: true,
      onPressed: () => context.go(aiSettingsLocation),
      icon: const Icon(Icons.tune_rounded, size: 18),
      label: Text(label),
    );
    if (!settings.aiEnabled) {
      if (settings.aiBillingStoppedAt != null) {
        final notSaved = ref.watch(
          chatControllerProvider.select((c) => c.pauseNotSaved),
        );
        return EmptyState(
          key: const Key('jarvis-empty-billing'),
          icon: Icons.money_off_rounded,
          title: 'AI is paused over billing',
          message: notSaved
              ? billingPauseNotSavedMessage
              : 'Anthropic refused a request over billing or a spend limit. '
                    'Check your credit in the Claude Console, then turn AI '
                    'back on.',
          action: toSettings('Open Settings › AI'),
        );
      }
      return EmptyState(
        key: const Key('jarvis-empty-off'),
        icon: Icons.power_settings_new_rounded,
        title: 'AI is off',
        message: 'Turn it on and add your Anthropic key to chat with JARVIS.',
        action: toSettings('Open Settings › AI'),
      );
    }
    return switch (key) {
      AsyncError(:final error) => EmptyState(
        key: const Key('jarvis-key-error'),
        icon: Icons.key_off_rounded,
        title: "Couldn't read your API key",
        message: keyStoreErrorMessage(
          error,
          platform: ref.read(keyStorePlatformProvider),
          action: KeyStoreAction.read,
        ),
        action: OutlinedButton.icon(
          key: const Key('jarvis-key-retry'),
          onPressed: () => ref.read(savedKeyProvider.notifier).retry(),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: const Text('Try again'),
        ),
      ),
      AsyncData(value: false) => EmptyState(
        key: const Key('jarvis-empty-key'),
        icon: Icons.key_rounded,
        title: 'Add your API key',
        message: 'JARVIS needs your Anthropic key, saved in Settings › AI.',
        action: toSettings('Open Settings › AI'),
      ),
      AsyncData() => switch (conversation) {
        AsyncError(:final error) => ErrorState(
          error: error,
          what: "Couldn't load the conversation.",
          onRetry: () => ref.invalidate(currentConversationProvider),
        ),
        AsyncData(:final value) => _Chat(conversation: value),
        _ => const LoadingState(),
      },
      _ => const LoadingState(),
    };
  }
}

class _SendIntent extends Intent {
  const _SendIntent();
}

/// The conversation and the composer.
class _Chat extends ConsumerStatefulWidget {
  const _Chat({required this.conversation});

  final AiConversation? conversation;

  @override
  ConsumerState<_Chat> createState() => _ChatState();
}

class _ChatState extends ConsumerState<_Chat> {
  final _text = TextEditingController();
  final _composer = FocusNode(debugLabel: 'jarvis composer');
  final _scroll = ScrollController();

  /// Whether the list follows the end as it grows: true until the person
  /// scrolls up, true again once they scroll back down to the end.
  bool _follow = true;

  /// The conversation whose messages were last shown from their end.
  String? _openedAt;

  /// The message sent, to be cleared from the composer once it's kept,
  /// unless something else was typed meanwhile.
  String? _clearWhenKept;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onTextChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _composer.requestFocus();
    });
  }

  @override
  void dispose() {
    _text
      ..removeListener(_onTextChanged)
      ..dispose();
    _composer.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onTextChanged() => setState(() {});

  /// Near enough to the end to count as there.
  static const _endSlack = 48.0;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is UserScrollNotification && n.direction == ScrollDirection.forward) {
      // Scrolling up to read: stop following.
      _follow = false;
    } else if (n is ScrollEndNotification) {
      final p = n.metrics;
      _follow = p.pixels >= p.maxScrollExtent - _endSlack;
    }
    return false;
  }

  /// After this frame, to the end, if the list is following it. A lazily
  /// built list only knows its true end once the last items are laid out,
  /// so it jumps again until it's there (a few frames at most).
  void _keepAtEnd([int tries = 4]) {
    if (!_follow) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_follow) return;
      final p = _scroll.position;
      if (p.pixels >= p.maxScrollExtent) return;
      _scroll.jumpTo(p.maxScrollExtent);
      if (tries > 1) _keepAtEnd(tries - 1);
    });
  }

  Future<void> _send() async {
    final chat = ref.read(chatControllerProvider);
    final text = _text.text;
    if (text.trim().isEmpty || chat.busy) return;
    if (ref.read(settingsProvider).aiConsentAt == null) {
      final yes = await showAiConsent(context);
      if (!mounted) return;
      if (!yes) {
        _composer.requestFocus();
        return;
      }
      final saved = await AssistantActions.of(context).acceptConsent();
      if (!mounted) return;
      if (!saved) {
        _composer.requestFocus();
        return;
      }
    }
    _follow = true;
    _clearWhenKept = text;
    _composer.requestFocus();
    await ref.read(chatControllerProvider.notifier).send(text);
  }

  /// Tells a screen reader, once, how the answer that just ended went.
  void _announce(ChatState chat) {
    final message = switch (chat.ended!) {
      AnswerOutcome.finished => answerFinishedAnnouncement,
      AnswerOutcome.cutShort => answerCutShortAnnouncement,
      AnswerOutcome.declined => answerDeclinedAnnouncement,
      AnswerOutcome.stopped => answerStoppedAnnouncement,
      AnswerOutcome.failed =>
        'The answer failed. ${chat.failures[chat.endedId] ?? failedAnswerFallback}',
    };
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        message,
        Directionality.of(context),
      ),
    );
  }

  Future<void> _retry(String answerId) async {
    _follow = true;
    await ref.read(chatControllerProvider.notifier).retry(answerId);
  }

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatControllerProvider);
    ref.listen(chatControllerProvider, (was, now) {
      // The message was kept (whether or not it then goes out): the
      // composer empties, unless it holds something typed since.
      if (was != null && now.keptMessages != was.keptMessages) {
        if (_clearWhenKept != null && _text.text == _clearWhenKept) {
          _text.clear();
        }
        _clearWhenKept = null;
      }
      if (now.phase == ChatPhase.idle) _clearWhenKept = null;
      if (was?.liveText != now.liveText) _keepAtEnd();
      if (was?.phase == ChatPhase.streaming &&
          now.phase == ChatPhase.idle &&
          now.ended != null) {
        _announce(now);
      }
    });
    final id = widget.conversation?.id;
    final messages = id == null
        ? const AsyncData(<AiMessage>[])
        : ref.watch(conversationMessagesProvider(id));
    if (id != null) {
      // Opens at the latest message, and follows new ones.
      ref.listen(
        conversationMessagesProvider(id).select((m) => m.value?.length),
        (_, _) => _keepAtEnd(),
      );
    }
    if (messages.hasValue && _openedAt != id) {
      _openedAt = id;
      _follow = true;
      _keepAtEnd();
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (chat.phase == ChatPhase.streaming) {
            ref.read(chatControllerProvider.notifier).stop();
          }
        },
      },
      child: LayoutBuilder(
        builder: (context, box) => _layout(box, messages, chat),
      ),
    );
  }

  /// The messages above, the notice and the composer below. In a short
  /// space (a small window, large text) the bottom part takes at most a
  /// little over half the height and scrolls, and the composer grows to
  /// fewer lines.
  Widget _layout(
    BoxConstraints box,
    AsyncValue<List<AiMessage>> messages,
    ChatState chat,
  ) {
    final short = box.maxHeight < 560;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: switch (messages) {
            AsyncError(:final error) => ErrorState(
              error: error,
              what: "Couldn't load the messages.",
              onRetry: () => ref.invalidate(conversationMessagesProvider),
            ),
            AsyncData(:final value) when value.isEmpty => const EmptyState(
              key: Key('jarvis-empty-chat'),
              icon: Icons.auto_awesome_rounded,
              title: 'Ask JARVIS anything',
              message: "It can't see your tasks, notes or calendar yet.",
            ),
            AsyncData(:final value) => _list(value, chat),
            _ => const LoadingState(),
          },
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: box.maxHeight * 0.55),
          child: SingleChildScrollView(
            primary: false,
            reverse: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (chat.notice case final notice?) _notice(notice, chat),
                _composerBar(chat, maxLines: short ? 3 : 6),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _list(List<AiMessage> messages, ChatState chat) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: SelectionArea(
        child: Scrollbar(
          controller: _scroll,
          child: ListView.separated(
            key: const Key('jarvis-messages'),
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(
              Insets.xxl,
              0,
              Insets.xxl,
              Insets.lg,
            ),
            itemCount: messages.length,
            separatorBuilder: (_, _) => const SizedBox(height: Insets.md),
            itemBuilder: (context, i) {
              final m = messages[i];
              final arriving = chat.answerId == m.id;
              return ChatMessage(
                key: ValueKey(m.id),
                message: m,
                streaming: arriving,
                liveText: arriving ? chat.liveText : null,
                failure: chat.failures[m.id],
                onRetry: chat.busy ? null : () => _retry(m.id),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _notice(String notice, ChatState chat) {
    final g = context.glass;
    final color = chat.noticeIsWarning
        ? AppPalette.warningText(isDark: g.isDark)
        : AppPalette.dangerText(isDark: g.isDark);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Insets.xxl, 0, Insets.xxl, Insets.sm),
      child: GlassSurface(
        key: const Key('jarvis-notice'),
        shadowStrength: 0.4,
        tint: color.withValues(alpha: 0.12),
        padding: const EdgeInsets.fromLTRB(
          Insets.md,
          Insets.sm,
          Insets.xs,
          Insets.sm,
        ),
        child: Row(
          children: [
            Icon(
              chat.noticeIsWarning
                  ? Icons.warning_amber_rounded
                  : Icons.block_rounded,
              color: color,
              size: 20,
            ),
            const SizedBox(width: Insets.sm),
            Expanded(
              child: Text(
                notice,
                style: context.text.bodyMedium?.copyWith(
                  color: g.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: Insets.sm),
            TextButton(
              key: const Key('jarvis-notice-settings'),
              onPressed: () => context.go(aiSettingsLocation),
              child: const Text('Settings › AI'),
            ),
            IconButton(
              key: const Key('jarvis-notice-close'),
              tooltip: 'Dismiss',
              onPressed: () {
                ref.read(chatControllerProvider.notifier).clearNotice();
                _composer.requestFocus();
              },
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ],
        ),
      ),
    );
  }

  Widget _composerBar(ChatState chat, {required int maxLines}) {
    final streaming = chat.phase == ChatPhase.streaming;
    final canSend = !chat.busy && _text.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Insets.xxl,
        Insets.xs,
        Insets.xxl,
        Insets.xl,
      ),
      child: GlassSurface(
        shadowStrength: 0.6,
        padding: const EdgeInsets.all(Insets.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.enter): _SendIntent(),
                  SingleActivator(LogicalKeyboardKey.numpadEnter):
                      _SendIntent(),
                },
                child: Actions(
                  actions: {
                    _SendIntent: CallbackAction<_SendIntent>(
                      onInvoke: (_) {
                        _send();
                        return null;
                      },
                    ),
                  },
                  child: TextField(
                    key: const Key('jarvis-composer'),
                    controller: _text,
                    focusNode: _composer,
                    minLines: 1,
                    maxLines: maxLines,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    decoration: const InputDecoration(
                      hintText: 'Message JARVIS',
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: Insets.sm),
            if (streaming)
              Tooltip(
                message: 'Stop the answer (Esc)',
                child: FilledButton.icon(
                  key: const Key('jarvis-stop'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppPalette.dangerFill,
                    foregroundColor: AppPalette.onDanger,
                  ),
                  onPressed: () =>
                      ref.read(chatControllerProvider.notifier).stop(),
                  icon: const Icon(Icons.stop_rounded, size: 18),
                  label: const Text('Stop'),
                ),
              )
            else
              Tooltip(
                message: 'Send (Enter)',
                child: FilledButton.icon(
                  key: const Key('jarvis-send'),
                  onPressed: canSend ? _send : null,
                  icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                  label: const Text('Send'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
