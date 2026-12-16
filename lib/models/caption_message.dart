class CaptionMessage {
  final String id;
  final String senderId;
  final String senderLang;
  final String originalText;
  final Map<String, String> translations;
  final bool isFinal;
  final int timestamp;

  CaptionMessage({
    required this.id,
    required this.senderId,
    required this.senderLang,
    required this.originalText,
    required this.translations,
    required this.isFinal,
    required this.timestamp,
  });

  String textForLanguage(String targetLangCode) {
    return translations[targetLangCode] ?? originalText;
  }

  Map<String, dynamic> toJson() => {
        'senderId': senderId,
        'senderLang': senderLang,
        'originalText': originalText,
        'translations': translations,
        'isFinal': isFinal,
        'timestamp': timestamp,
      };

  factory CaptionMessage.fromJson(String id, Map<dynamic, dynamic> json) {
    final rawTranslations = json['translations'] as Map<dynamic, dynamic>? ?? {};
    return CaptionMessage(
      id: id,
      senderId: json['senderId']?.toString() ?? '',
      senderLang: json['senderLang']?.toString() ?? 'en-US',
      originalText: json['originalText']?.toString() ?? '',
      translations: rawTranslations.map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      ),
      isFinal: json['isFinal'] == true,
      timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
    );
  }
}