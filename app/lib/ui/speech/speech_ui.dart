// Error messages shared by system and cloud voice input.

import '../../l10n/l10n.dart';
import '../../speech/deepseek_speech.dart';

String speechErrorText(L10n l10n, Object error) => switch (error) {
  DeepSeekSpeechError(:final failure) => switch (failure) {
    DeepSeekSpeechFailure.noCredential => l10n.speechNoCredential,
    DeepSeekSpeechFailure.accountUnusable => l10n.speechAccountUnusable,
    DeepSeekSpeechFailure.signIn => l10n.speechSignIn,
    DeepSeekSpeechFailure.unauthorized => l10n.speechUnauthorized,
    DeepSeekSpeechFailure.insufficientBalance => l10n.speechBalance,
    DeepSeekSpeechFailure.rateLimited => l10n.speechRateLimited,
    DeepSeekSpeechFailure.rejected => l10n.speechNotHeard,
    DeepSeekSpeechFailure.tooLarge => l10n.speechTooLong,
    DeepSeekSpeechFailure.busy => l10n.speechBusy,
    DeepSeekSpeechFailure.network => l10n.speechNetwork,
    DeepSeekSpeechFailure.protocol => l10n.speechListenFailed,
    DeepSeekSpeechFailure.insecure => l10n.speechInsecure,
  },
  _ => l10n.speechListenFailed,
};
