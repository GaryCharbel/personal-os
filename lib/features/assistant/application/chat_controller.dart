import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/db/app_database.dart';
import '../../../data/repositories/ai_usage_repository.dart';
import '../../../data/repositories/assistant_repository.dart';
import '../../../domain/models/ai_limits.dart';
import '../../../domain/models/ai_model_defaults.dart';
import '../../../domain/models/app_settings.dart';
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

/// What an answer's usage row is settled at.
enum SettleBasis {
  /// The usage Anthropic reported at the end of a complete answer.
  reported,

  /// The input (the real count when Anthropic reported it, otherwise the
  /// estimate) plus every output token the request allowed: the request
  /// may have been billed, but the real output count, which only comes
  /// at the very end, never did.
  maximumOutput,

  /// Nothing: the request can't have been billed.
  nothing,
}

/// The rule for an answer that ended with [last]:
///
/// | How it ended                                         | Settled at    |
/// |------------------------------------------------------|---------------|
/// | Complete, with an input count and the final output    | reported      |
/// | Complete, without either count                        | maximumOutput |
/// | Never left this computer                              | nothing       |
/// | An error status with no answer stream (any 4xx/5xx,   | nothing       |
/// | a redirect, and a billing refusal: 402 or the spend   |               |
/// | cap's 429, which still locks AI first)                |               |
/// | A billing error inside a stream                       | maximumOutput |
/// | Stop, a timeout, a cut-off, another error in the      | maximumOutput |
/// | stream, a 200 that wasn't a stream, a connection lost |               |
/// | after it may have gone out                            |               |
///
/// An error status means Anthropic refused the request before working on
/// it; once a stream has started, it may have been billed.
SettleBasis settleBasisOf(StreamUpdate last) => switch (last) {
  StreamDone(:final usageFinal) =>
    usageFinal ? SettleBasis.reported : SettleBasis.maximumOutput,
  StreamFailed(:final reach)
      when reach == RequestReach.notSent || reach == RequestReach.refused =>
    SettleBasis.nothing,
  _ => SettleBasis.maximumOutput,
};

/// What a finished request is settled at: its [basis], its cost and the
/// token counts it was counted with (null when none were reported and it
/// counts at the estimate, or when nothing was billed).
class SettledUsage {
  const SettledUsage(this.basis, this.costMicros, this.tokens);

  final SettleBasis basis;
  final int costMicros;
  final AiTokenUsage? tokens;
}

/// What a request that ended with [last] is settled at (see
/// [settleBasisOf]), for a request whose input was estimated at
/// [estimatedInputTokens] and that allowed [maxOutputTokens], priced on
/// [model] with the person's [overrides] (through [responseCostMicros] or
/// [worstCaseCostMicros], so the long-prompt card and corrections count).
SettledUsage settledUsageOf(
  StreamUpdate last, {
  required int estimatedInputTokens,
  required int maxOutputTokens,
  required AiModel model,
  Map<String, ModelPrices> overrides = const {},
}) {
  final reported = switch (last) {
    StreamDone(:final usage) => usage,
    StreamFailed(:final usage) => usage,
    StreamCancelled(:final usage) => usage,
    StreamText() => null,
  };
  switch (settleBasisOf(last)) {
    case SettleBasis.nothing:
      return const SettledUsage(SettleBasis.nothing, 0, null);
    case SettleBasis.reported:
      final tokens = _tokensOf(reported!);
      return SettledUsage(
        SettleBasis.reported,
        responseCostMicros(tokens, model, overrides: overrides),
        tokens,
      );
    case SettleBasis.maximumOutput:
      if (reported == null) {
        return SettledUsage(
          SettleBasis.maximumOutput,
          worstCaseCostMicros(
            inputTokens: estimatedInputTokens,
            maxOutputTokens: maxOutputTokens,
            model: model,
            overrides: overrides,
          ),
          null,
        );
      }
      final tokens = AiTokenUsage(
        input: reported.input,
        output: reported.output > maxOutputTokens
            ? reported.output
            : maxOutputTokens,
        cacheRead: reported.cacheRead,
        cacheWrite: reported.cacheWrite,
      );
      return SettledUsage(
        SettleBasis.maximumOutput,
        responseCostMicros(tokens, model, overrides: overrides),
        tokens,
      );
  }
}

/// What to say when a request whose worst case is [worstMicros] could
/// never be sent under [limits], whatever was spent (so waiting for the
/// month to reset wouldn't help); null when it fits. Landing exactly on
/// the stop amount fits.
String? neverFitsMessage({required int worstMicros, required AiLimits limits}) {
  if (worstMicros <= limits.stopMicros) return null;
  final limit = formatUsd(limits.stopAtCents);
  final raise = limits.stopAtCents < aiStopCapCents
      ? ', or raise the limit (up to ${formatUsd(aiStopCapCents)})'
      : '';
  return "This message can't be sent under the $limit monthly limit: with "
      'the conversation so far it could cost up to '
      '${formatUsd(centsUp(worstMicros))}. Start a New conversation or '
      'shorten the message, or lower Max reply length or choose a cheaper '
      'model in Settings › AI$raise.';
}

AiTokenUsage _tokensOf(StreamUsage u) => AiTokenUsage(
  input: u.input,
  output: u.output,
  cacheRead: u.cacheRead,
  cacheWrite: u.cacheWrite,
);

/// What the page says when AI was paused over billing but the pause could
/// not be saved. The pause is in force anyway (AI shows off in Settings ›
/// AI) and the next setting saved writes it along.
const billingPauseNotSavedMessage =
    'Anthropic refused a request over billing, so AI is paused. The pause '
    'could not be saved yet: it is saved with the next setting you change, '
    'and restarting the app before that would lift it.';

// ================================================================= state

enum ChatPhase {
  idle,

  /// Checking the limit and the key, keeping the message: nothing sent yet.
  starting,

  /// An answer is arriving, or the one that arrived is being settled.
  streaming,
}

/// How an answer that was sent ended, as a screen reader is told.
enum AnswerOutcome { finished, cutShort, declined, stopped, failed }

/// The [AnswerOutcome] of an answer that ended with [last].
AnswerOutcome answerOutcomeOf(StreamUpdate last) => switch (last) {
  StreamDone(:final end) => switch (end) {
    AnswerEnd.complete => AnswerOutcome.finished,
    AnswerEnd.lengthLimit => AnswerOutcome.cutShort,
    AnswerEnd.refused => AnswerOutcome.declined,
  },
  StreamCancelled() => AnswerOutcome.stopped,
  StreamFailed() || StreamText() => AnswerOutcome.failed,
};

/// The JARVIS page's chat: whether a request is in flight, the answer
/// arriving ([liveText] for [answerId]), a [notice] above the composer
/// (a refusal, or a warning near the limit), why answers failed in this
/// session, and how the last answer sent ended ([ended], for [endedId]).
class ChatState {
  const ChatState({
    this.phase = ChatPhase.idle,
    this.answerId,
    this.liveText = '',
    this.notice,
    this.noticeIsWarning = false,
    this.failures = const {},
    this.ended,
    this.endedId,
    this.keptMessages = 0,
    this.pauseNotSaved = false,
  });

  final ChatPhase phase;
  final String? answerId;
  final String liveText;
  final String? notice;
  final bool noticeIsWarning;

  /// Answer id → what happened and what to do.
  final Map<String, String> failures;

  /// How the last answer sent in this session ended; null before one has.
  final AnswerOutcome? ended;
  final String? endedId;

  /// How many messages this session has written to a conversation. The
  /// composer empties when it rises, whether or not the message then goes
  /// out (one that doesn't is kept with a failed answer and Retry).
  final int keptMessages;

  /// Whether AI was paused over billing for this session only, because
  /// the pause could not be saved ([billingPauseNotSavedMessage]).
  final bool pauseNotSaved;

  /// Whether a request is in flight: only one at a time. It stays true
  /// until the answer is settled (and, after a billing refusal, AI is
  /// locked).
  bool get busy => phase != ChatPhase.idle;

  ChatState copyWith({
    ChatPhase? phase,
    String? Function()? answerId,
    String? liveText,
    String? Function()? notice,
    bool? noticeIsWarning,
    Map<String, String>? failures,
    AnswerOutcome? Function()? ended,
    String? Function()? endedId,
    int? keptMessages,
    bool? pauseNotSaved,
  }) => ChatState(
    phase: phase ?? this.phase,
    answerId: answerId == null ? this.answerId : answerId(),
    liveText: liveText ?? this.liveText,
    notice: notice == null ? this.notice : notice(),
    noticeIsWarning: noticeIsWarning ?? this.noticeIsWarning,
    failures: failures ?? this.failures,
    ended: ended == null ? this.ended : ended(),
    endedId: endedId == null ? this.endedId : endedId(),
    keptMessages: keptMessages ?? this.keptMessages,
    pauseNotSaved: pauseNotSaved ?? this.pauseNotSaved,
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
///    says why, as does a message whose worst case could never fit under
///    the limit.
/// 2. Only one request at a time: while one is in flight, send and retry
///    do nothing.
/// 3. A usage row reserving the request's worst case is written before the
///    request goes out, so a crash can never lose spend.
/// 4. The settings are read again just before the request goes out; if
///    they no longer allow it (AI turned off, a billing stop, a changed
///    model or limit), nothing is sent.
/// 5. The answer streams in, redrawn at most [showEvery] and written to
///    the database a few times a second.
/// 6. The usage row is settled ([settledUsageOf]): a complete answer at
///    the real token counts, anything that may have been billed without
///    a final count at its maximum output. Only then is the chat idle.
///
/// A billing refusal (402, or Anthropic's spend cap) turns AI off first,
/// and locks it until it's turned back on in Settings › AI; nothing
/// retries on its own. Stop keeps the partial answer, marked stopped and
/// counted at its maximum. A failed answer keeps what arrived and can be
/// retried, through the guard again.
class ChatController extends Notifier<ChatState> {
  /// How often the arriving answer is written to the database.
  static const writeEvery = Duration(milliseconds: 250);

  /// How often, at most, the arriving answer is redrawn (its Markdown is
  /// parsed again each time).
  static const showEvery = Duration(milliseconds: 100);

  Completer<void>? _stop;
  Timer? _writeTimer;
  Timer? _showTimer;
  bool _showPending = false;
  bool _recovered = false;

  AssistantRepository get _repo => ref.read(assistantRepositoryProvider);
  AiUsageRepository get _usage => ref.read(aiUsageRepositoryProvider);

  @override
  ChatState build() {
    ref.onDispose(() {
      _writeTimer?.cancel();
      _showTimer?.cancel();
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
        keep: (model, at) async {
          final answerId = (await _repo.startExchange(
            conversationId: current?.id,
            text: message,
            model: model,
            at: at,
          )).answerId;
          if (ref.mounted) {
            state = state.copyWith(keptMessages: state.keptMessages + 1);
          }
          return answerId;
        },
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

  /// Why [settings] don't allow sending at all (AI off, paused over
  /// billing, not accepted), or null when they do.
  static String? _offReason(AppSettings settings) {
    if (!settings.aiEnabled || settings.aiBillingStoppedAt != null) {
      return settings.aiBillingStoppedAt != null
          ? 'AI is paused because Anthropic refused a request over billing. '
                'Check your credit and limits in the Claude Console, then '
                'turn AI back on in Settings › AI.'
          : 'AI is off. Turn it on in Settings › AI to send messages.';
    }
    if (settings.aiConsentAt == null) {
      return 'Messages you send here go to Anthropic using your own key. '
          'Accept the note above to start.';
    }
    return null;
  }

  /// Why the [latest] settings no longer allow a request prepared with
  /// [before], or null when they still do.
  static String? _changedReason(AppSettings before, AppSettings latest) {
    final off = _offReason(latest);
    if (off != null) return 'Nothing was sent. $off';
    final same =
        AiModelDefaults.resolve(latest.aiModelId).id ==
            AiModelDefaults.resolve(before.aiModelId).id &&
        latest.aiMaxOutputTokens == before.aiMaxOutputTokens &&
        latest.aiWarnAtCents == before.aiWarnAtCents &&
        latest.aiStopAtCents == before.aiStopAtCents &&
        mapEquals(latest.aiPriceOverrides, before.aiPriceOverrides);
    return same
        ? null
        : 'Your AI settings changed while this message was being sent, so '
              'nothing was sent. Retry to send it with the new settings.';
  }

  /// The steps after the message is chosen. [keep] writes it (and the
  /// pending answer) and returns the answer's id, or null when it's gone.
  Future<SendOutcome> _run({
    required List<ChatTurn> turns,
    required Future<String?> Function(String model, DateTime at) keep,
  }) async {
    final settings = ref.read(settingsProvider);
    if (_offReason(settings) case final reason?) return _refuse(reason);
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
    final estimate = estimatePromptTokens(request);
    final worst = worstCaseCostMicros(
      inputTokens: estimate,
      maxOutputTokens: request.maxTokens,
      model: model,
      overrides: settings.aiPriceOverrides,
    );
    final limits = AiLimits.of(
      warnAtCents: settings.aiWarnAtCents,
      stopAtCents: settings.aiStopAtCents,
    );
    if (neverFitsMessage(worstMicros: worst, limits: limits)
        case final tooBig?) {
      log.info('ai message refused: it can never fit under the limit');
      return _refuse(tooBig);
    }
    final (monthStart, _) = spendMonth(now);
    // Between a restore and the end of a request that was running during
    // it, that request's reservation is not in the pending total (the
    // restore took its row; its cost is recorded when it finishes). That is
    // safe only while one request can be in flight at a time.
    final spend = await _usage.monthSpend(monthStart);
    final check = checkBudget(
      spentMicros: spend.settledMicros,
      pendingMicros: spend.pendingMicros,
      nextCostMicros: worst,
      limits: limits,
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

    // 4. The settings again, with nothing awaited between this and the
    // request going out.
    if (!ref.mounted) return SendOutcome.ignored;
    if (_changedReason(settings, ref.read(settingsProvider))
        case final reason?) {
      log.info('ai message not sent: the settings changed');
      await _abandon(answerId, usageId, reason);
      return _refuse(reason);
    }

    // 5. The answer.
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
      ended: () => null,
      endedId: () => null,
    );
    final text = StringBuffer();
    StreamUpdate? last;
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
          (update) {
            switch (update) {
              case StreamText(text: final piece):
                text.write(piece);
                _show(text);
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
                last = update;
            }
          },
          onError: (Object e, StackTrace st) {
            log.error('the answer stream failed', e, st);
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
        );
    await done.future;
    await sub.cancel();
    _stop = null;
    _writeTimer?.cancel();
    _writeTimer = null;
    _showTimer?.cancel();
    _showTimer = null;
    _showPending = false;
    // The whole text, however recently it was last redrawn.
    if (ref.mounted) state = state.copyWith(liveText: text.toString());

    // 6. Settled before the chat is idle, so nothing new can go out while
    // a billing stop is being written.
    final ending = last ?? StreamFailed(classifyAiFailure(cutOff: true));
    try {
      await _settle(
        ending,
        answerId: answerId,
        usageId: usageId,
        text: text.toString(),
        estimate: estimate,
        maxOutputTokens: request.maxTokens,
        model: model,
        overrides: settings.aiPriceOverrides,
        ms: watch.elapsedMilliseconds,
      );
    } on Object catch (e, st) {
      log.error('settling an answer', e, st);
    }
    if (ref.mounted) {
      state = state.copyWith(
        phase: ChatPhase.idle,
        answerId: () => null,
        liveText: '',
        ended: () => answerOutcomeOf(ending),
        endedId: () => answerId,
      );
    }
    return SendOutcome.sent;
  }

  /// Shows [text] as the arriving answer: at once when it hasn't been
  /// redrawn in the last [showEvery], otherwise once that time is up.
  void _show(StringBuffer text) {
    if (!ref.mounted) return;
    if (_showTimer != null) {
      _showPending = true;
      return;
    }
    state = state.copyWith(liveText: text.toString());
    void tick() {
      _showTimer = null;
      if (!_showPending || !ref.mounted) return;
      _showPending = false;
      state = state.copyWith(liveText: text.toString());
      _showTimer = Timer(showEvery, tick);
    }

    _showTimer = Timer(showEvery, tick);
  }

  /// Gives up on a request before it was sent: the answer fails with
  /// [reason] and its reservation is released.
  Future<void> _abandon(String answerId, String usageId, String reason) async {
    await _repo.finishAnswer(answerId, '', AiMessageStatus.failed);
    await _usage.finish(
      usageId,
      status: AiUsageStatus.error,
      costMicros: 0,
      errorType: 'notSent',
      latencyMs: 0,
    );
    await _noteMonthSpend();
    if (ref.mounted) {
      state = state.copyWith(failures: {...state.failures, answerId: reason});
    }
  }

  /// 6. Writes how the answer ended and settles its usage row. A billing
  /// refusal locks AI before anything else is written.
  Future<void> _settle(
    StreamUpdate last, {
    required String answerId,
    required String usageId,
    required String text,
    required int estimate,
    required int maxOutputTokens,
    required AiModel model,
    required Map<String, ModelPrices> overrides,
    required int ms,
  }) async {
    if (last case StreamFailed(:final failure) when failure.stopsSpending) {
      await _lockOverBilling();
    }
    final settled = settledUsageOf(
      last,
      estimatedInputTokens: estimate,
      maxOutputTokens: maxOutputTokens,
      model: model,
      overrides: overrides,
    );
    final tokens = settled.tokens;
    final (status, usageStatus, errorType) = switch (last) {
      StreamDone(:final end) => (answerStatusOf(end), AiUsageStatus.ok, null),
      StreamCancelled() => (
        AiMessageStatus.stopped,
        AiUsageStatus.ok,
        'stopped',
      ),
      StreamFailed(:final failure) => (
        AiMessageStatus.failed,
        AiUsageStatus.error,
        failure.kind.name,
      ),
      StreamText() => (AiMessageStatus.failed, AiUsageStatus.error, null),
    };
    if (last case StreamFailed(:final failure) when ref.mounted) {
      state = state.copyWith(
        failures: {
          ...state.failures,
          answerId: failure.stopsSpending
              ? billingLockedMessage
              : failure.message,
        },
      );
    }
    await _repo.finishAnswer(answerId, text, status);
    await _usage.finish(
      usageId,
      status: usageStatus,
      costMicros: settled.costMicros,
      inputTokens: tokens?.input,
      outputTokens: tokens?.output,
      cacheReadTokens: tokens?.cacheRead,
      cacheWriteTokens: tokens?.cacheWrite,
      model: last is StreamDone ? last.model : null,
      errorType: errorType,
      latencyMs: ms,
    );
    await _noteMonthSpend();
  }

  /// Counts the month right after a usage row is settled, so its cost
  /// reaches the figure kept outside the database (which a restore can't
  /// lower) even while nothing is showing the month. A failure is logged:
  /// the next count records it.
  Future<void> _noteMonthSpend() async {
    if (!ref.mounted) return;
    try {
      await _usage.noteMonthSpend(ref.read(nowProvider));
    } on Object catch (e, st) {
      log.error('ai spend not noted after a request', e, st);
    }
  }

  /// Turns AI off after a billing refusal; Settings › AI turns it back on.
  /// The pause holds for this session at once; when it can't be saved the
  /// page says so ([ChatState.pauseNotSaved]) and the settling goes on.
  Future<void> _lockOverBilling() async {
    if (!ref.mounted) return;
    try {
      await ref
          .read(settingsProvider.notifier)
          .update(
            (s) => s.copyWith(
              aiEnabled: false,
              aiBillingStoppedAt: ref.read(nowProvider),
            ),
          );
      if (ref.mounted) state = state.copyWith(pauseNotSaved: false);
    } on Object catch (e, st) {
      log.error('turning AI off after a billing refusal', e, st);
      if (ref.mounted) state = state.copyWith(pauseNotSaved: true);
    }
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
