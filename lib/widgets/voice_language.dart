import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Language used by the microphone buttons (speech to text).
/// The choice is remembered on the phone.
class VoiceLanguage {
  static const _prefsKey = 'voice_input_locale';

  /// (locale id, label). The phone's speech engine decides which of these
  /// actually work; offline use needs that language's offline pack.
  static const List<(String, String)> options = [
    ('en_IN', 'English'),
    ('ml_IN', 'Malayalam - മലയാളം'),
    ('hi_IN', 'Hindi - हिन्दी'),
    ('ta_IN', 'Tamil - தமிழ்'),
    ('te_IN', 'Telugu - తెలుగు'),
    ('kn_IN', 'Kannada - ಕನ್ನಡ'),
    ('bn_IN', 'Bengali - বাংলা'),
    ('mr_IN', 'Marathi - मराठी'),
    ('gu_IN', 'Gujarati - ગુજરાતી'),
    ('pa_IN', 'Punjabi - ਪੰਜਾਬੀ'),
    ('ur_PK', 'Urdu - اردو'),
    ('ar_AE', 'Arabic - العربية'),
    ('fil_PH', 'Filipino'),
    ('id_ID', 'Indonesian'),
    ('ms_MY', 'Malay'),
    ('zh_CN', 'Chinese - 中文'),
    ('ja_JP', 'Japanese - 日本語'),
    ('ko_KR', 'Korean - 한국어'),
    ('th_TH', 'Thai - ไทย'),
    ('vi_VN', 'Vietnamese'),
    ('ru_RU', 'Russian - Русский'),
    ('uk_UA', 'Ukrainian'),
    ('tr_TR', 'Turkish'),
    ('el_GR', 'Greek'),
    ('es_ES', 'Spanish'),
    ('pt_BR', 'Portuguese'),
    ('fr_FR', 'French'),
    ('de_DE', 'German'),
    ('it_IT', 'Italian'),
    ('nl_NL', 'Dutch'),
    ('pl_PL', 'Polish'),
    ('ro_RO', 'Romanian'),
  ];

  /// Current locale id; English until the saved choice is loaded.
  static final ValueNotifier<String> current = ValueNotifier<String>('en_IN');
  static bool _loaded = false;

  static String labelFor(String id) =>
      options.firstWhere((o) => o.$1 == id, orElse: () => (id, id)).$2;

  /// Short name for the chip, e.g. "Malayalam".
  static String shortLabel(String id) => labelFor(id).split(' - ').first;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefsKey);
      if (saved != null && options.any((o) => o.$1 == saved)) current.value = saved;
    } catch (_) {/* keep English */}
  }

  static Future<void> set(String id) async {
    current.value = id;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, id);
    } catch (_) {/* still used for this session */}
  }
}

/// Small chip showing the voice language; tap to change it.
class VoiceLanguageChip extends StatefulWidget {
  final Color accent;
  const VoiceLanguageChip({super.key, this.accent = const Color(0xFF4C9EFF)});

  @override
  State<VoiceLanguageChip> createState() => _VoiceLanguageChipState();
}

class _VoiceLanguageChipState extends State<VoiceLanguageChip> {
  @override
  void initState() {
    super.initState();
    VoiceLanguage.load();
  }

  Future<void> _pick() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text('Voice input language',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'Speak in this language with the mic. Use "Translate to English" afterwards.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final o in VoiceLanguage.options)
                      ListTile(
                        key: Key('voiceLang_${o.$1}'),
                        dense: true,
                        title: Text(o.$2),
                        trailing: o.$1 == VoiceLanguage.current.value
                            ? Icon(Icons.check_rounded, color: widget.accent)
                            : null,
                        onTap: () => Navigator.pop(context, o.$1),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null) await VoiceLanguage.set(chosen);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: VoiceLanguage.current,
      builder: (context, id, _) => ActionChip(
        key: const Key('voiceLanguageChip'),
        avatar: Icon(Icons.mic_rounded, size: 16, color: widget.accent),
        label: Text(VoiceLanguage.shortLabel(id), style: const TextStyle(fontSize: 12)),
        tooltip: 'Voice input language',
        onPressed: _pick,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}
