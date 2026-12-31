import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/assistant_repository.dart';
import '../../../domain/services/chat_request.dart';
import '../../notes/presentation/note_markdown_view.dart';

/// The stopped marker's tooltip: why a stopped answer costs what it does.
const stoppedAnswerTooltip =
    'A stopped answer counts toward your monthly AI limit at its maximum '
    'cost (every token of Max reply length): Anthropic reports what an '
    'answer used only when it finishes.';

/// What a screen reader hears when an answer finishes.
const answerFinishedAnnouncement = 'JARVIS finished answering.';

/// What a screen reader hears when an answer is stopped.
const answerStoppedAnnouncement =
    'Answer stopped. What arrived is kept; it counts at its maximum cost.';

/// What a screen reader hears when an answer reached the length limit.
const answerCutShortAnnouncement =
    'JARVIS finished answering, cut short at the reply length limit.';

/// What a screen reader hears when JARVIS declined to answer.
const answerDeclinedAnnouncement = 'JARVIS declined to answer.';

/// What a failed answer says when this session doesn't know why (it
/// failed before the app was last closed).
const failedAnswerFallback =
    'This answer did not finish. Retry to send your message again.';

/// One message on the JARVIS page: the person's on the right, JARVIS's on
/// the left. An answer shows its Markdown (code in monospace), and how it
/// ended when it didn't simply finish: stopped, cut short, declined, or
/// failed with what to do and Retry. Text is selected through the list's
/// selection area.
class ChatMessage extends StatelessWidget {
  const ChatMessage({
    super.key,
    required this.message,
    this.liveText,
    this.streaming = false,
    this.failure,
    this.onRetry,
  });

  final AiMessage message;

  /// The answer's text as it arrives (newer than the saved text).
  final String? liveText;

  /// Whether this answer is the one arriving now.
  final bool streaming;

  /// Why it failed, when this session knows.
  final String? failure;

  /// Sends the message again; null while another request is in flight.
  final VoidCallback? onRetry;

  bool get _isUser => message.role == ChatRole.user.name;

  @override
  Widget build(BuildContext context) =>
      _isUser ? _userBubble(context) : _answer(context);

  Widget _userBubble(BuildContext context) {
    final g = context.glass;
    return Align(
      alignment: Alignment.centerRight,
      child: FractionallySizedBox(
        widthFactor: 0.72,
        alignment: Alignment.centerRight,
        child: Align(
          alignment: Alignment.centerRight,
          child: DecoratedBox(
            key: Key('jarvis-message-${message.id}'),
            decoration: BoxDecoration(
              color: g.accent.withValues(alpha: g.isDark ? 0.22 : 0.14),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(Radii.lg),
                topRight: Radius.circular(Radii.lg),
                bottomLeft: Radius.circular(Radii.lg),
                bottomRight: Radius.circular(Radii.sm),
              ),
              border: Border.all(color: g.accent.withValues(alpha: 0.35)),
              boxShadow: [glassShadow(context, 0.4)],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Insets.lg,
                vertical: Insets.md,
              ),
              child: Text(
                message.content,
                style: context.text.bodyLarge?.copyWith(
                  color: g.textPrimary,
                  height: 1.4,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _answer(BuildContext context) {
    final g = context.glass;
    final text = liveText ?? message.content;
    final status = message.status;
    final waiting = streaming || status == AiMessageStatus.pending;
    final isDark = g.isDark;
    return Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: 0.86,
        alignment: Alignment.centerLeft,
        child: Align(
          alignment: Alignment.centerLeft,
          child: GlassSurface(
            key: Key('jarvis-message-${message.id}'),
            shadowStrength: 0.55,
            padding: const EdgeInsets.all(Insets.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconChip(
                      icon: Icons.auto_awesome_rounded,
                      color: g.accent,
                      size: 26,
                    ),
                    const SizedBox(width: Insets.sm),
                    Text(
                      'JARVIS',
                      style: context.text.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
                if (text.trim().isNotEmpty) ...[
                  const SizedBox(height: Insets.sm),
                  NoteMarkdown(body: text),
                ],
                if (waiting) ...[
                  const SizedBox(height: Insets.sm),
                  const StreamingIndicator(key: Key('jarvis-streaming')),
                ] else
                  ..._ending(context, status, isDark),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _ending(BuildContext context, String status, bool isDark) {
    final g = context.glass;
    Widget note(IconData icon, String label, Color color, {Key? key}) =>
        Padding(
          key: key,
          padding: const EdgeInsets.only(top: Insets.sm),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: context.text.bodySmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        );
    final amber = AppPalette.warningText(isDark: isDark);
    switch (status) {
      case AiMessageStatus.stopped:
        return [
          Tooltip(
            message: stoppedAnswerTooltip,
            child: note(
              Icons.stop_circle_outlined,
              'Stopped. What arrived is kept, counted at its maximum.',
              g.textSecondary,
              key: const Key('jarvis-stopped'),
            ),
          ),
        ];
      case AiMessageStatus.cutShort:
        return [
          note(
            Icons.short_text_rounded,
            'Reached the reply length limit. Raise Max reply length in '
            'Settings › AI for longer answers.',
            amber,
            key: const Key('jarvis-cut-short'),
          ),
        ];
      case AiMessageStatus.refused:
        return [
          note(
            Icons.block_rounded,
            'JARVIS declined to answer this. Try asking another way.',
            amber,
            key: const Key('jarvis-refused'),
          ),
        ];
      case AiMessageStatus.failed:
        final danger = AppPalette.dangerText(isDark: isDark);
        return [
          Padding(
            key: const Key('jarvis-failed'),
            padding: const EdgeInsets.only(top: Insets.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Icons.error_rounded, size: 18, color: danger),
                ),
                const SizedBox(width: Insets.sm),
                Expanded(
                  child: Text(
                    failure ?? failedAnswerFallback,
                    style: context.text.bodyMedium?.copyWith(
                      color: danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Insets.sm),
          OutlinedButton.icon(
            key: const Key('jarvis-retry'),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Retry'),
          ),
        ];
      default:
        return const [];
    }
  }
}

/// Three dots that pulse while an answer is being written; with Reduce
/// motion on they hold still, with "Writing" beside them.
class StreamingIndicator extends StatelessWidget {
  const StreamingIndicator({super.key});

  @override
  Widget build(BuildContext context) {
    final g = context.glass;
    final still = context.reduceMotion;
    Widget dot(int i) {
      final d = Container(
        width: 7,
        height: 7,
        margin: const EdgeInsets.only(right: 5),
        decoration: BoxDecoration(color: g.accent, shape: BoxShape.circle),
      );
      if (still) return d;
      return d
          .animate(onPlay: (c) => c.repeat(reverse: true))
          .fade(
            begin: 0.25,
            end: 1,
            delay: Duration(milliseconds: 160 * i),
            duration: const Duration(milliseconds: 480),
          );
    }

    return Semantics(
      label: 'JARVIS is writing',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          dot(0),
          dot(1),
          dot(2),
          const SizedBox(width: 4),
          Text(
            'Writing',
            style: context.text.bodySmall?.copyWith(
              color: g.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
