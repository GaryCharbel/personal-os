import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/ai_usage_repository.dart';
import '../../../data/repositories/assistant_repository.dart';
import '../../../domain/models/ai_limits.dart';
import '../../../domain/models/ai_model_defaults.dart';
import '../../../domain/services/ai_cost.dart';
import '../../../domain/services/ai_errors.dart';
import '../../../domain/services/budget_guard.dart';
import '../../../domain/services/chat_request.dart';
import '../../../domain/services/key_store_errors.dart';
import '../../../services/ai/message_stream.dart';
import '../../../services/log_redaction.dart';
import '../../../services/logger.dart';
import 'ai_settings.dart';

// ============================================================ pure rules

/// The `ai_messages.status` for an answer that ended with [end].
String answerStatusOf(AnswerEnd end) => switch (end) {
  AnswerEnd.complete => AiMessageStatus.sent,
  AnswerEnd.lengthLimit => AiMessageStatus.cutShort,
  AnswerEnd.refused => AiMessageStatus.refused,
};

/// Whether a request that failed with [failure] can't have been billed:
/// it never reached Anthropic (offline, or something else answered), or
/// Anthropic refused it with an error status before answering.
bool billedNothing(AiFailure failure) =>
    failure.kind == AiFailureKind.offline ||
    failure.kind == AiFailureKind.intercepted ||
    (failure.status != null && failure.status != 200);

/// What a finished request is settled at: the cost of the [usage] Anthropic
/// reported on [model]; nothing when [nothingBilled]; otherwise (it may
/// have been billed but no usage came) the [reservedMicros] worst case.
int settledCostMicros({
  required AiTokenUsage? usage,
  required bool nothingBilled,
  required int reservedMicros,
  required AiModel model,
  Map<String, ModelPrices> overrides = const {},
}) {
  if (usage != null) {
    return responseCostMicros(usage, model, overrides: overrides);
  }
  return nothingBilled ? 0 : reservedMicros;
}

AiTokenUsage? _tokensOf(StreamUsage? u) => u == null
    ? null
    : AiTokenUsage(
        input: u.input,
        output: u.output,
        cacheRead: u.cacheRead,
        cacheWrite: u.cacheWrite,
      );

// ================================================================= state

enum ChatPhase {
  idle,

  /// Checking the limit and the key, keeping the message: nothing sent yet.
  starting,

  /// An answer is arriving.
  streaming,
}

/// The JARVIS page's chat: whether a request is in flight, the answer
/// arriving ([liveText] for [answerId]), a [notice] above the composer
/// (a refusal, or a warning near the limit), and why answers failed in
/// this session.
class ChatState {
  const ChatState({
    this.phase = ChatPhase.idle,
    this.answerId,
    this.liveText = '',
    this.notice,
    this.noticeIsWarning = false,
    this.failures = const {},
  });

  final ChatPhase phase;
  final String? answerId;
  final String liveText;
  final String? notice;
  final bool noticeIsWarning;

  /// Answer id → what happened and what to do.
  final Map<String, String> failures;

  /// Whether a request is in flight: only one at a time.
  bool get busy => phase != ChatPhase.idle;

  ChatState copyWith({
    ChatPhase? phase,
    String? Function()? answerId,
    String? liveText,
    String? Function()? notice,
    bool? noticeIsWarning,
    Map<String, String>? failures,
  }) => ChatState(
    phase: phase ?? this.phase,
    answerId: answerId == null ? this.answerId : answerId(),
    liveText: liveText ?? this.liveText,
    notice: notice == null ? this.notice : notice(),
    noticeIsWarning: noticeIsWarning ?? this.noticeIsWarning,
    failures: failures ?? this.failures,
  );
}

/// What came of asking to send.
enum SendOutcome {
  /// The request went out (its answer may still fail; see the message).
  sent,

  /// Nothing to send, or a request is already in flight.
  ignored,

  /// Not sent: AI is off, not accepted, no key, or the limit refused it.
  /// [ChatState.notice] says why and what to do.
  refused,
}

// ============================================================ controller

/// Sends messages to JARVIS, always in this order:
///
/// 1. The spend guard first: a refusal sends nothing (zero requests) and
///    says why.
/// 2. Only one request at a time: while one is in flight, send and retry
///    do nothing.
/// 3. A usage row reserving the request's worst case is written before the
///    request goes out, so a crash can never lose spend.
/// 4. The answer streams in, written to the database a few times a second.
/// 5. The usage row is settled with the real token counts, or keeps the
///    worst case when the answer died without any usage.
///
/// A billing refusal (402, or Anthropic's spend cap) turns AI off and
/// locks it until it's turned back on in Settings › AI; nothing retries on
/// its own. Stop keeps the partial answer, marked stopped, at its real
/// cost. A failed answer keeps what arrived and can be retried, through
/// the guard again.
class ChatController extends Notifier<ChatState> {
  /// How often the arriving answer is written to the database.
  static const writeEvery = Duration(milliseconds: 250);

  Completer<void>? _stop;
  Timer? _writeTimer;
  bool _recovered = false;

  AssistantRepository get _repo => ref.read(assistantRepositoryProvider);
  AiUsageRepository get _usage => ref.read(aiUsageRepositoryProvider);

  @override
  ChatState build() {
    ref.onDispose(() {
      _writeTimer?.cancel();
      if (_stop case final stop? when !stop.isCompleted) stop.complete();
    });
    if (!_recovered) {
      _recovered = true;
      // An answer still pending was cut off by the app closing.
      unawaited(
        _repo.failInterrupted().catchError((Object e, StackTrace st) {
          log.error('marking interrupted answers failed', e, st);
          return 0;
        }),
      );
    }
    return const ChatState();
  }

  /// Sends [text] in the current conversation (a new one when there's
  /// none).
  Future<SendOutcome> send(String text) async {
    final message = text.trim();
    if (message.isEmpty || state.busy) return SendOutcome.ignored;
    state = state.copyWith(phase: ChatPhase.starting, notice: () => null);
    try {
      final current = await _repo.current();
      final previous = current == null
          ? const <ChatTurn>[]
          : await _repo.turnsOf(current.id);
      return await _run(
        turns: [...previous, ChatTurn(ChatRole.user, message)],
        keep: (model, at) async => (await _repo.startExchange(
          conversationId: current?.id,
          text: message,
          model: model,
          at: at,
        )).answerId,
      );
    } on Object catch (e, st) {
      return _unexpected('sending a message', e, st);
    }
  }

  /// Sends the message before the failed answer [answerId] again, through
  /// the guard again, into the same answer.
  Future<SendOutcome> retry(String answerId) async {
    if (state.busy) return SendOutcome.ignored;
    state = state.copyWith(phase: ChatPhase.starting, notice: () => null);
    try {
      final turns = await _repo.turnsBefore(answerId);
      if (turns.isEmpty || turns.last.role != ChatRole.user) {
        state = state.copyWith(phase: ChatPhase.idle);
        return SendOutcome.ignored;
      }
      return await _run(
        turns: turns,
        keep: (model, at) async =>
            await _repo.restartAnswer(answerId, model: model) ? answerId : null,
      );
    } on Object catch (e, st) {
      return _unexpected('retrying an answer', e, st);
    }
  }

  /// Stops the answer arriving: the connection is closed and what arrived
  /// is kept.
  void stop() {
    if (_stop case final stop? when !stop.isCompleted) stop.complete();
  }

  /// Forgets the notice above the composer.
  void clearNotice() => state = state.copyWith(notice: () => null);

  /// The steps after the message is chosen. [keep] writes it (and the
  /// pending answer) and returns the answer's id, or null when it's gone.
  Future<SendOutcome> _run({
    required List<ChatTurn> turns,
    required Future<String?> Function(String model, DateTime at) keep,
  }) async {
    final settings = ref.read(settingsProvider);
    if (!settings.aiEnabled) {
      return _refuse(
        settings.aiBillingStoppedAt != null
            ? 'AI is paused because Anthropic refused a request over billing. '
                  'Check your credit and limits in the Claude Console, then '
                  'turn AI back on in Settings › AI.'
            : 'AI is off. Turn it on in Settings › AI to send messages.',
      );
    }
    if (settings.aiConsentAt == null) {
      return _refuse(
        'Messages you send here go to Anthropic using your own key. Accept '
        'the note above to start.',
      );
    }
    final model = AiModelDefaults.resolve(settings.aiModelId);
    final request = ChatRequest(
      model: model.id,
      system: jarvisSystemPrompt(
        userName: settings.userName,
        today: ref.read(todayProvider),
      ),
      turns: historyForRequest(turns),
      maxTokens: settings.aiMaxOutputTokens,
    );

    // 1. The guard, before anything else can reach the network.
    final now = ref.read(nowProvider);
    final (monthStart, _) = spendMonth(now);
    final spend = await _usage.monthSpend(monthStart);
    final worst = worstCaseCostMicros(
      inputTokens: estimatePromptTokens(request),
      maxOutputTokens: request.maxTokens,
      model: model,
      overrides: settings.aiPriceOverrides,
    );
    final check = checkBudget(
      spentMicros: spend.settledMicros,
      pendingMicros: spend.pendingMicros,
      nextCostMicros: worst,
      limits: AiLimits.of(
        warnAtCents: settings.aiWarnAtCents,
        stopAtCents: settings.aiStopAtCents,
      ),
      now: now,
      billingLocked: settings.aiBillingStoppedAt != null,
      dayFirst: settings.dayFirst,
    );
    if (!check.allowed) {
      log.info('ai message refused by the spend guard', {
        'refusal': check.refusal,
      });
      return _refuse(check.message!);
    }

    final String? key;
    try {
      key = await ref.read(secretStoreProvider).read();
    } on Object catch (e, st) {
      log.error('ai message could not read the key', e, st);
      return _refuse(
        keyStoreErrorMessage(
          e,
          platform: ref.read(keyStorePlatformProvider),
          action: KeyStoreAction.read,
        ),
      );
    }
    if (key == null || key.isEmpty) {
      return _refuse(
        'No API key is saved on this computer. Add yours in Settings › AI, '
        'then send again.',
      );
    }

    // The message (or the retried answer), then 3. the reservation, both
    // before the request is sent.
    final answerId = await keep(model.id, now);
    if (answerId == null) {
      state = state.copyWith(phase: ChatPhase.idle);
      return SendOutcome.ignored;
    }
    final usageId = await _usage.recordPending(
      model: model.id,
      feature: 'chat',
      reservedMicros: worst,
      at: now,
    );

    // 4. The answer.
    final stop = Completer<void>();
    _stop = stop;
    final watch = Stopwatch()..start();
    final failures = {...state.failures}..remove(answerId);
    state = state.copyWith(
      phase: ChatPhase.streaming,
      answerId: () => answerId,
      liveText: '',
      notice: check.verdict == BudgetVerdict.warn
          ? () => check.message
          : () => null,
      noticeIsWarning: check.verdict == BudgetVerdict.warn,
      failures: failures,
    );
    final text = StringBuffer();
    final done = Completer<void>();
    final sub = ref
        .read(aiClientProvider)
        .streamMessage(
          key,
          request,
          cancel: stop.future,
          timeout: Duration(seconds: settings.aiTimeoutSeconds),
        )
        .listen(
          (update) async {
            switch (update) {
              case StreamText(text: final piece):
                text.write(piece);
                if (ref.mounted) {
                  state = state.copyWith(liveText: text.toString());
                }
                _writeTimer ??= Timer(writeEvery, () {
                  _writeTimer = null;
                  unawaited(
                    _repo
                        .updateAnswerText(answerId, text.toString())
                        .catchError((Object e, StackTrace st) {
                          log.error('writing an arriving answer', e, st);
                          return false;
                        }),
                  );
                });
              case StreamDone() || StreamFailed() || StreamCancelled():
                _writeTimer?.cancel();
                _writeTimer = null;
                try {
                  await _settle(
                    update,
                    answerId: answerId,
                    usageId: usageId,
                    text: text.toString(),
                    reserved: worst,
                    model: model,
                    overrides: settings.aiPriceOverrides,
                    ms: watch.elapsedMilliseconds,
                  );
                } on Object catch (e, st) {
                  log.error('settling an answer', e, st);
                } finally {
                  if (!done.isCompleted) done.complete();
                }
            }
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
        );
    await done.future;
    await sub.cancel();
    _stop = null;
    if (ref.mounted) {
      state = state.copyWith(
        phase: ChatPhase.idle,
        answerId: () => null,
        liveText: '',
      );
    }
    return SendOutcome.sent;
  }

  /// 5. Writes how the answer ended and settles its usage row.
  Future<void> _settle(
    StreamUpdate last, {
    required String answerId,
    required String usageId,
    required String text,
    required int reserved,
    required AiModel model,
    required Map<String, ModelPrices> overrides,
    required int ms,
  }) async {
    switch (last) {
      case StreamDone(:final usage, :final end, model: final answeredBy):
        await _repo.finishAnswer(answerId, text, answerStatusOf(end));
        await _usage.finish(
          usageId,
          status: AiUsageStatus.ok,
          costMicros: settledCostMicros(
            usage: _tokensOf(usage),
            nothingBilled: false,
            reservedMicros: reserved,
            model: model,
            overrides: overrides,
          ),
          inputTokens: usage.input,
          outputTokens: usage.output,
          cacheReadTokens: usage.cacheRead,
          cacheWriteTokens: usage.cacheWrite,
          model: answeredBy,
          latencyMs: ms,
        );
      case StreamCancelled(:final usage):
        await _repo.finishAnswer(answerId, text, AiMessageStatus.stopped);
        await _usage.finish(
          usageId,
          status: AiUsageStatus.ok,
          costMicros: settledCostMicros(
            usage: _tokensOf(usage),
            nothingBilled: false,
            reservedMicros: reserved,
            model: model,
            overrides: overrides,
          ),
          inputTokens: usage?.input,
          outputTokens: usage?.output,
          cacheReadTokens: usage?.cacheRead,
          cacheWriteTokens: usage?.cacheWrite,
          errorType: 'stopped',
          latencyMs: ms,
        );
      case StreamFailed(:final failure, :final usage):
        await _repo.finishAnswer(answerId, text, AiMessageStatus.failed);
        await _usage.finish(
          usageId,
          status: AiUsageStatus.error,
          costMicros: settledCostMicros(
            usage: _tokensOf(usage),
            nothingBilled: billedNothing(failure),
            reservedMicros: reserved,
            model: model,
            overrides: overrides,
          ),
          inputTokens: usage?.input,
          outputTokens: usage?.output,
          cacheReadTokens: usage?.cacheRead,
          cacheWriteTokens: usage?.cacheWrite,
          errorType: failure.kind.name,
          latencyMs: ms,
        );
        if (failure.stopsSpending) await _lockOverBilling();
        if (ref.mounted) {
          state = state.copyWith(
            failures: {...state.failures, answerId: failure.message},
          );
        }
      case StreamText():
        break;
    }
  }

  /// Turns AI off after a billing refusal; Settings › AI turns it back on.
  Future<void> _lockOverBilling() async {
    if (!ref.mounted) return;
    await ref
        .read(settingsProvider.notifier)
        .update(
          (s) => s.copyWith(
            aiEnabled: false,
            aiBillingStoppedAt: ref.read(nowProvider),
          ),
        );
  }

  SendOutcome _refuse(String message) {
    state = state.copyWith(
      phase: ChatPhase.idle,
      notice: () => message,
      noticeIsWarning: false,
    );
    return SendOutcome.refused;
  }

  SendOutcome _unexpected(String doing, Object e, StackTrace st) {
    log.error('ai chat failed while $doing', e, st);
    if (!ref.mounted) return SendOutcome.refused;
    return _refuse(
      'The message could not be sent because of a problem in the app '
      '(${describeError(e)}). Try again; if it keeps happening, restart '
      'Personal OS.',
    );
  }
}

final chatControllerProvider = NotifierProvider<ChatController, ChatState>(
  ChatController.new,
);

// ============================================================== reading

/// The current conversation (the newest), or null before the first.
final currentConversationProvider = StreamProvider<AiConversation?>(
  (ref) => ref.watch(assistantRepositoryProvider).watchCurrent(),
);

/// A conversation's messages, oldest first.
final conversationMessagesProvider = StreamProvider.autoDispose
    .family<List<AiMessage>, String>(
      (ref, id) => ref.watch(assistantRepositoryProvider).watchMessages(id),
    );

/// Whether a key is saved (the key itself is never held).
final hasSavedKeyProvider = Provider<AsyncValue<bool>>(
  (ref) => ref.watch(savedKeyProvider).whenData((masked) => masked != null),
);
