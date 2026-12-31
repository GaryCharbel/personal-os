/// What a failure of the system's key store means for the person using the
/// app, on the platform they use. Pure: the platform is passed in, never
/// read here.
///
/// Where the key is kept (flutter_secure_storage):
/// - Windows: encrypted with Windows data protection for the signed-in
///   Windows account, in a file in the app's own folder. Another account or
///   another PC can't decrypt it, and the store deletes a file it can't
///   decrypt.
/// - macOS: the Keychain.
/// - Linux: the system keyring (the Secret Service: GNOME Keyring,
///   KWallet).
library;

/// The platforms whose key stores word their failures differently.
enum KeyStorePlatform { windows, macos, linux, other }

/// What went wrong in the key store, as far as the app can tell.
enum KeyStoreFailure {
  /// The keyring or keychain is locked, or refused to hand the key over.
  locked,

  /// The keyring service isn't running or didn't answer (Linux).
  notRunning,

  /// The saved key can't be decrypted on this Windows account, and the
  /// store has already removed it.
  undecryptable,

  /// Nothing is saved under the key's name.
  notFound,

  /// Anything else.
  unknown;

  /// Whether the store removed the entry itself when this happened, so a
  /// second read finds nothing.
  bool get clearsEntry => this == undecryptable;
}

/// What the app was doing with the key store.
enum KeyStoreAction {
  read,

  /// Reading the store to see whether a key is already saved, just before
  /// saving one (a saved key is never written over).
  checkBeforeSave,
  save,
  delete,
}

/// An actionable message for [failure] while doing [action] on [platform]:
/// what happened and what to do.
String keyStoreMessage(
  KeyStoreFailure failure, {
  required KeyStorePlatform platform,
  required KeyStoreAction action,
}) => switch ((platform, action)) {
  (KeyStorePlatform.windows, KeyStoreAction.read) =>
    failure == KeyStoreFailure.undecryptable
        ? "The saved key can't be decrypted on this Windows account (it was "
              'saved by another user or on another PC). Paste your key again.'
        : "Windows couldn't open the app's saved key file. Restart Personal "
              'OS and try again; if it keeps failing, paste your key again.',
  (KeyStorePlatform.windows, KeyStoreAction.checkBeforeSave) =>
    "Windows couldn't open the app's saved key file to check for a key "
        'saved before, so the new key was not saved. Restart Personal OS, '
        'then try again.',
  (KeyStorePlatform.windows, KeyStoreAction.save) =>
    failure == KeyStoreFailure.undecryptable
        ? "The key saved before couldn't be decrypted on this Windows "
              'account, so it was cleared. Save your key again.'
        : "Windows couldn't save the key in the app's folder. Check that the "
              'disk has free space, then try again.',
  (KeyStorePlatform.windows, KeyStoreAction.delete) =>
    "Windows couldn't remove the key from the app's folder. Restart "
        'Personal OS, then try again.',
  (KeyStorePlatform.linux, KeyStoreAction.read) =>
    'The system keyring is locked or not running. Unlock it, then try again.',
  (KeyStorePlatform.linux, KeyStoreAction.checkBeforeSave) =>
    "The system keyring is locked or not running, so the app couldn't "
        'check for a saved key and the new key was not saved. Unlock it, '
        'then try again.',
  (KeyStorePlatform.linux, KeyStoreAction.save) =>
    'The system keyring is locked or not running, so the key was not saved. '
        'Unlock it, then try again.',
  (KeyStorePlatform.linux, KeyStoreAction.delete) =>
    'The system keyring is locked or not running, so the key was not '
        'removed. Unlock it, then try again.',
  (KeyStorePlatform.macos, KeyStoreAction.read) =>
    "Keychain didn't release the key. Unlock your keychain, then try again.",
  (KeyStorePlatform.macos, KeyStoreAction.checkBeforeSave) =>
    "Keychain didn't let the app check for a saved key, so the new key "
        'was not saved. Unlock your keychain, then try again.',
  (KeyStorePlatform.macos, KeyStoreAction.save) =>
    "Keychain didn't accept the key. Unlock your keychain, then try again.",
  (KeyStorePlatform.macos, KeyStoreAction.delete) =>
    "Keychain didn't remove the key. Unlock your keychain, then try again.",
  (KeyStorePlatform.other, _) =>
    "The system's key store didn't answer. Unlock it or sign in again, then "
        'try again.',
};

/// Whether a read that found nothing ([found] false) means the key was
/// cleared by the store after [lastFailure], rather than never saved.
bool keyWasCleared({
  required KeyStoreFailure? lastFailure,
  required bool found,
}) => !found && (lastFailure?.clearsEntry ?? false);

/// What Settings says once the store has cleared a key it couldn't read.
String keyClearedMessage(KeyStorePlatform platform) =>
    platform == KeyStorePlatform.windows
    ? "The saved key couldn't be decrypted on this Windows account, so it "
          'was cleared. Paste your key again.'
    : "The saved key couldn't be read, so it was cleared. Paste your key "
          'again.';
