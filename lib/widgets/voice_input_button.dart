import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'voice_language.dart';

/// Microphone button for a text field: tap, speak, and the words are added to
/// [controller] (after any text already there). Tap again to stop.
///
/// Uses the phone's speech engine, so it also works offline when the phone
/// has the offline speech pack for the language installed.
class VoiceInputButton extends StatefulWidget {
  final TextEditingController controller;
  final Color idleColor;
  final Color activeColor;

  const VoiceInputButton({
    super.key,
    required this.controller,
    this.idleColor = Colors.grey,
    this.activeColor = Colors.redAccent,
  });

  @override
  State<VoiceInputButton> createState() => _VoiceInputButtonState();
}

class _VoiceInputButtonState extends State<VoiceInputButton> {
  // One speech engine for the whole app; only one field listens at a time.
  static final SpeechToText _speech = SpeechToText();
  static bool _initialized = false;
  static bool _available = false;
  static _VoiceInputButtonState? _active;

  bool _listening = false;
  String _baseText = '';

  // Android ends a recognition session at the first short pause (very quickly
  // for languages such as Malayalam). Keep listening by starting a new session
  // until the surveyor taps stop, stays silent for [_silenceLimit], or
  // [_maxListen] passes.
  static const Duration _silenceLimit = Duration(seconds: 10);
  static const Duration _maxListen = Duration(minutes: 3);
  bool _userStopped = false;
  bool _restartPending = false;
  bool _heardWords = false;
  DateTime _startedAt = DateTime.now();
  DateTime _lastWordsAt = DateTime.now();
  static final Set<String> _checkedLocales = <String>{};

  @override
  void initState() {
    super.initState();
    // Load the saved voice language in the background (never blocks the mic).
    VoiceLanguage.load();
  }

  @override
  void dispose() {
    if (identical(_active, this)) {
      _active = null;
      _speech.stop();
    }
    super.dispose();
  }

  static void _onStatus(String status) {
    if (status == 'done' || status == 'notListening') {
      _active?._sessionEnded();
    }
  }

  bool get _canContinue {
    final now = DateTime.now();
    return _listening &&
        !_userStopped &&
        now.difference(_startedAt) < _maxListen &&
        now.difference(_lastWordsAt) < _silenceLimit;
  }

  /// One recognition session ended: start another, or turn the mic off.
  void _sessionEnded() {
    if (!mounted || !identical(_active, this)) return;
    if (!_canContinue) {
      _setListening(false);
      return;
    }
    if (_restartPending) return;
    _restartPending = true;
    // Give the engine a moment to release before listening again.
    Future<void>.delayed(const Duration(milliseconds: 300), () async {
      _restartPending = false;
      if (!mounted || !identical(_active, this) || !_canContinue) {
        _setListening(false);
        return;
      }
      _baseText = widget.controller.text.trimRight();
      await _listenOnce();
    });
  }

  static void _onError(SpeechRecognitionError error) {
    _active?._handleError(error.errorMsg);
  }

  void _setListening(bool value) {
    if (!mounted || _listening == value) return;
    setState(() => _listening = value);
    if (!value && identical(_active, this)) _active = null;
  }

  void _handleError(String code) {
    // A pause / nothing recognised in this session: keep listening.
    if ((code == 'error_no_match' || code == 'error_speech_timeout' ||
            code == 'error_busy' || code == 'error_recognizer_busy' || code == 'error_client') &&
        _canContinue) {
      _sessionEnded();
      return;
    }
    if (code == 'error_no_match' || code == 'error_speech_timeout') {
      _setListening(false);
      if (_heardWords) return; // words were captured; just stop quietly
    }
    _setListening(false);
    // Make sure the engine and its timers are fully stopped.
    _speech.cancel();
    final String message;
    switch (code) {
      case 'error_permission':
        message = 'Microphone permission is needed for voice input.';
        break;
      case 'error_no_match':
      case 'error_speech_timeout':
        message = "Didn't catch that. Tap the mic and try again.";
        break;
      case 'error_network':
      case 'error_network_timeout':
      case 'error_server':
      case 'error_server_disconnected':
      case 'error_language_unavailable':
      case 'error_language_not_supported':
        message = VoiceLanguage.current.value.startsWith('en')
            ? 'Voice input needs internet, or the offline speech pack. '
                'Download it in phone Settings > Google > Voice > Offline speech recognition.'
            : '${VoiceLanguage.shortLabel(VoiceLanguage.current.value)} voice input needs internet, '
                'or that language\'s offline speech pack (phone Settings > Google > Voice).';
        break;
      default:
        message = 'Voice input stopped ($code). Please try again.';
    }
    _showMessage(message);
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  void _onResult(SpeechRecognitionResult result) {
    if (!identical(_active, this)) return;
    final words = result.recognizedWords.trim();
    if (words.isEmpty) return;
    _heardWords = true;
    _lastWordsAt = DateTime.now();
    final text = _baseText.isEmpty ? words : '$_baseText $words';
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _toggle() async {
    if (_listening) {
      _userStopped = true;
      await _speech.stop();
      _setListening(false);
      return;
    }

    // Stop another field that is still listening.
    final other = _active;
    if (other != null && !identical(other, this)) {
      await _speech.stop();
      other._setListening(false);
    }

    if (!_initialized) {
      _initialized = true;
      try {
        _available = await _speech.initialize(
          onStatus: _onStatus,
          onError: _onError,
        );
      } catch (_) {
        _available = false;
      }
    }
    if (!_available) {
      _initialized = false; // retry next time (e.g. after granting permission)
      _showMessage(
        'Voice input is not available on this device, or the microphone '
        'permission was denied.',
      );
      return;
    }

    _baseText = widget.controller.text.trimRight();
    _active = this;
    _userStopped = false;
    _restartPending = false;
    _heardWords = false;
    _startedAt = DateTime.now();
    _lastWordsAt = DateTime.now();
    setState(() => _listening = true);
    await _warnIfLanguageMissing();
    await _listenOnce();
  }

  /// Tells the surveyor once per language when the phone's speech engine
  /// does not list it (it may still work online).
  Future<void> _warnIfLanguageMissing() async {
    final id = VoiceLanguage.current.value;
    if (id.startsWith('en') || _checkedLocales.contains(id)) return;
    _checkedLocales.add(id);
    try {
      final locales = await _speech.locales();
      if (locales.isEmpty) return; // the engine does not report its languages
      final lang = id.split('_').first.toLowerCase();
      final found = locales.any((l) =>
          l.localeId.replaceAll('-', '_').toLowerCase().split('_').first == lang);
      if (!found) {
        _showMessage('${VoiceLanguage.shortLabel(id)} is not listed by this phone\'s speech engine. '
            'Add it in the Google app > Settings > Voice > Languages (and download it for offline use).');
      }
    } catch (_) {/* only a hint */}
  }

  Future<void> _listenOnce() async {
    try {
      await _speech.listen(
        onResult: _onResult,
        listenOptions: SpeechListenOptions(
          listenFor: _maxListen,
          pauseFor: const Duration(seconds: 5),
          partialResults: true,
          listenMode: ListenMode.dictation,
          cancelOnError: true,
          localeId: VoiceLanguage.current.value,
        ),
      );
    } catch (_) {
      _setListening(false);
      _showMessage('Voice input could not start. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: _listening ? 'Stop voice input' : 'Speak to type',
      onPressed: _toggle,
      icon: Icon(
        _listening ? Icons.stop_circle_rounded : Icons.mic_rounded,
        color: _listening ? widget.activeColor : widget.idleColor,
      ),
    );
  }
}
