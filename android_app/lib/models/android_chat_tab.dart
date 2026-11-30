class AndroidChatTab {
  String id;
  String title;
  String url;
  double scrollY;
  String? messageAnchor;
  double anchorOffset;
  bool isHome;
  bool pinned;
  int lastUsedAtMs;

  AndroidChatTab({
    required this.id,
    required this.title,
    required this.url,
    this.scrollY = 0,
    this.messageAnchor,
    this.anchorOffset = 0,
    this.isHome = false,
    this.pinned = false,
    int? lastUsedAtMs,
  }) : lastUsedAtMs = lastUsedAtMs ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'url': url,
        'scrollY': scrollY,
        if (messageAnchor != null) 'messageAnchor': messageAnchor,
        if (messageAnchor != null) 'anchorOffset': anchorOffset,
        'isHome': isHome,
        if (!isHome && pinned) 'pinned': true,
        'lastUsedAtMs': lastUsedAtMs,
      };

  static String? validAnchor(dynamic value) => value is String &&
      RegExp(r'^message-[A-Za-z0-9_-]{1,128}$').hasMatch(value) ? value : null;
  static double safeOffset(dynamic value) => value is num && value.isFinite
      ? value.toDouble().clamp(-10000, 10000).toDouble() : 0;

  factory AndroidChatTab.fromJson(Map<String, dynamic> json) {
    return AndroidChatTab(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Chat',
      url: json['url']?.toString() ?? 'https://spicychat.ai/',
      scrollY: (json['scrollY'] as num?)?.toDouble() ?? 0,
      messageAnchor: validAnchor(json['messageAnchor']),
      anchorOffset: safeOffset(json['anchorOffset']),
      isHome: json['isHome'] == true,
      pinned: json['isHome'] != true && json['pinned'] == true,
      lastUsedAtMs: (json['lastUsedAtMs'] as num?)?.toInt(),
    );
  }
}

class AndroidTabRouteResult {
  final AndroidChatTab tab;
  final bool activeTabChanged;
  final bool created;

  const AndroidTabRouteResult({
    required this.tab,
    required this.activeTabChanged,
    required this.created,
  });
}
