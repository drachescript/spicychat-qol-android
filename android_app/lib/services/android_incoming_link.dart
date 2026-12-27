/// Only explicit, supported HTTPS routes. Never handle auth callbacks or
/// query/fragment data from another application's intent.
class AndroidIncomingLink {
  static final _path=RegExp(r'^/(?:chats/?|(?:chat|chatbot|creator|profile|lorebook|rulebook)/[A-Za-z0-9_@-]+(?:/[A-Za-z0-9_@-]+)?/?)?$');
  static Uri? parse(String? raw) {
    if(raw==null||raw.length>2048||!RegExp(r'^https://(?:www\.)?spicychat\.ai/').hasMatch(raw)||raw.contains(RegExp(r'[\s\x00-\x1f\x7f]'))) return null;
    final uri=Uri.tryParse(raw);
    if(uri==null||uri.scheme!='https'||!const {'spicychat.ai','www.spicychat.ai'}.contains(uri.host)||
        uri.userInfo.isNotEmpty||uri.hasPort||uri.hasQuery||uri.hasFragment||
        !_path.hasMatch(uri.path)||raw.contains('%')) {return null;}
    return uri;
  }
}
