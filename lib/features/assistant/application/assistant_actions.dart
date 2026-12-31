import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/widgets/common.dart';
import '../../../services/log_redaction.dart';
import '../../../services/logger.dart';
import 'ai_settings.dart';
import 'chat_controller.dart';

/// User-facing JARVIS page operations: each reports what happened or an
/// actionable error. Like the other actions, they hold the app's container
/// and messenger so messages survive the widget that started them.
class AssistantActions {
  AssistantActions._(this._container, this._messenger);

  factory AssistantActions.of(BuildContext context) => AssistantActions._(
    ProviderScope.containerOf(context, listen: false),
    ScaffoldMessenger.of(context),
  );

  final ProviderContainer _container;
  final ScaffoldMessengerState _messenger;

  /// Records that the person accepted that messages go to Anthropic with
  /// their own key. True when it was saved. When it can't be saved, consent
  /// stays not given ([applyAiSetting]: not given is the stricter value), so
  /// nothing can be sent until it is.
  Future<bool> acceptConsent() async {
    try {
      await applyAiSetting(
        _container,
        (s) => s.copyWith(aiConsentAt: _container.read(nowProvider)),
      );
      return true;
    } on Object catch (e, st) {
      log.error('ai consent could not be saved', e, st);
      final why = describeError(e is AiSettingNotSaved ? e.error : e);
      Toast.errorOn(
        _messenger,
        "Couldn't save your answer ($why), so nothing was sent and your "
        'message is still there. Send it again to try again; if it keeps '
        'failing, restart Personal OS.',
      );
      return false;
    }
  }

  /// Starts a new, empty conversation (or keeps the current one when it's
  /// still empty). Not while an answer is arriving. True when done.
  Future<bool> newConversation() async {
    if (_container.read(chatControllerProvider).busy) return false;
    try {
      await _container
          .read(assistantRepositoryProvider)
          .newConversation(at: _container.read(nowProvider));
      Toast.successOn(_messenger, 'New conversation started.');
      return true;
    } on Object catch (e, st) {
      log.error('new ai conversation failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't start a new conversation (${describeError(e)}). Try "
        'again; if it keeps failing, restart Personal OS.',
      );
      return false;
    }
  }

  /// Deletes the conversation [id] and its messages for good (the caller
  /// asked first). Not while an answer is arriving. True when it's gone.
  Future<bool> deleteConversation(String id) async {
    if (_container.read(chatControllerProvider).busy) return false;
    try {
      final gone = await _container
          .read(assistantRepositoryProvider)
          .deleteConversation(id);
      Toast.successOn(
        _messenger,
        gone
            ? 'Conversation deleted from this computer.'
            : 'That conversation was already deleted.',
      );
      return true;
    } on Object catch (e, st) {
      log.error('ai conversation delete failed', e, st);
      Toast.errorOn(
        _messenger,
        "Couldn't delete the conversation (${describeError(e)}); it's "
        'still there. Try again; if it keeps failing, restart Personal OS.',
      );
      return false;
    }
  }
}
