import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'android_native_evidence.dart';

/// Fixed-endpoint, read-only adapters. Never logs bearer credentials, response
/// bodies, raw Memory IDs or text. No caller-provided URLs or mutation requests.
class AndroidNativeReaders {
  static const memoryType='DS_NATIVE_MEMORY_PROBE';
  static const favoritesType='DS_FAVORITES_RECOVERY_SEARCH';
  static const personaImageType='DS_FETCH_PERSONA_IMAGE_DATA_URL';
  static const maxPages=10;
  static const pageSize=50;
  static const maxBody=2*1024*1024;
  static final instance=AndroidNativeReaders();
  final _memoryInFlight=<String>{};
  final _cooldowns=<String,int>{};
  final _failures=<String,int>{};
  bool _favoriteBusy=false;

  static Map<String,dynamic> fail(String status,{int httpStatus=0,int observed=0,int retry=0}) =>
      {'ok':false,'status':status,'httpStatus':httpStatus,'observedCount':observed,'paginationComplete':false,'retryAfterMs':retry};
  static String? accountSubject(Object? raw,int now) {
    if(raw is! String || raw.length>12000 || !RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$').hasMatch(raw)) return null;
    try {
      final claims=jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(raw.split('.')[1]))));
      if(claims is! Map || claims['exp'] is! num || (claims['exp'] as num)*1000<=now+30000) return null;
      final value=claims['user_id']??claims['sub']??claims['uid'];
      return value is String && value.isNotEmpty && value.length<256 && !RegExp(r'[\x00-\x20\x7f]').hasMatch(value)?value:null;
    } catch (_) {return null;}
  }
  // Match the reviewed MAIN-world scope exactly, including issuer. A token
  // for a different account must not be used even if a caller supplies a valid
  // document token and a well-formed scope string.
  static String? bearerScope(Object? token,int now) {
    if(accountSubject(token,now)==null) return null;
    try {
      final claims=jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize((token as String).split('.')[1]))));
      if(claims is! Map||claims['iss'] is! String||claims['sub'] is! String||
          (claims['iss'] as String).isEmpty||(claims['sub'] as String).isEmpty) {
        return null;
      }
      return sha256.convert(utf8.encode('dsq-quota-bearer-v1:${jsonEncode([claims['iss'],claims['sub']])}')).toString();
    }catch(_){return null;}
  }
  static String? memoryText(Map<String,dynamic> item) {
    for(final field in ['content','text','memory','description']) {
      final value=item[field];
      if(value is String) return value;
      if(value is Map&&value['text'] is String) return value['text'] as String;
    }
    return null;
  }
  static Map<String,String>? memoryFingerprints(String scope,List<Map<String,dynamic>> items) {
    final result=<String,String>{};
    String digest(String value)=>sha256.convert(utf8.encode('$scope:$value')).toString();
    for(final item in items) {
      final id=item['id']??item['memory_id'],text=memoryText(item);
      if(id is! String||text==null||text.length>16000) return null;
      final key=digest(id.toLowerCase());
      if(result.containsKey(key)) return null;
      final updated=item['updated_at']??item['updatedAt'];
      result[key]=digest(jsonEncode([id.toLowerCase(),text,updated is String||updated is num?updated:null]));
    }
    return result;
  }
  static Map<String,int> memoryQuality(List<Map<String,dynamic>> items) {
    final counts=<String,int>{for(final key in ['empty','veryShort','long','overNativeLimit','exactDuplicateTexts','uncertain','ambiguousReference','unstructured','possibleConflicts'])key:0};
    final canonical=<String,int>{},candidates=<({String subject,bool negative})>[];
    void add(String key)=>counts[key]=counts[key]!+1;
    final unsure=RegExp(r'\b(?:maybe|perhaps|might|probably|possibly|seems?|i think|unsure|not sure)\b');
    final pronoun=RegExp(r'^(?:he|she|they|it|this|that|him|her|his|their)\b');
    final negative=RegExp(r"\b(?:not|never|no|isn't|wasn't|doesn't)\b");
    for(final item in items) {
      final text=memoryText(item)??'',length=text.length;
      if(length==0) add('empty');
      if(length>0&&length<30) add('veryShort');
      if(length>200) add('long');
      if(length>250) add('overNativeLimit');
      final normalized=text.toLowerCase().replaceAll(RegExp(r'\s+'),' ').trim();
      if(normalized.isEmpty) continue;
      canonical[normalized]=(canonical[normalized]??0)+1;
      if(unsure.hasMatch(normalized)) add('uncertain');
      if(pronoun.hasMatch(normalized)) add('ambiguousReference');
      if(normalized.length>=100&&!RegExp(r'[.!?;:\n]').hasMatch(text)) add('unstructured');
      if(candidates.length<300) {
        final subject=normalized.substring(0,math.min(90,normalized.length)).replaceAll(negative,'').replaceAll(RegExp(r'\s+'),' ');
        if(subject.length>=22) candidates.add((subject:subject,negative:negative.hasMatch(normalized)));
      }
    }
    counts['exactDuplicateTexts']=canonical.values.fold<int>(0,(sum,n)=>sum+math.max(0,n-1));
    for(var i=0;i<candidates.length;i++) {
      for(var j=i+1;j<candidates.length;j++) {
        if(candidates[i].subject==candidates[j].subject&&candidates[i].negative!=candidates[j].negative) {
          add('possibleConflicts');break;
        }
      }
    }
    return counts;
  }
  static int? estimateTokens(List<Map<String,dynamic>> items) {
    // Deliberately approximate saved text size, not model context usage.
    var total=0;
    for(final item in items) {
      String? text;
      for(final field in ['content','text','memory','description']) {
        final candidate=item[field];
        if(candidate is String){text=candidate;break;}
        if(candidate is Map && candidate['text'] is String){text=candidate['text'] as String;break;}
      }
      if(text==null||text.length>16000) return null;
      if(text.trim().isEmpty) continue;
      var weight=0.0;
      for(final rune in text.runes) {
        if(String.fromCharCode(rune).trim().isEmpty)continue;
        if(rune>=0x400&&rune<=0x52f){weight+=3;}
        else if((rune>=0x3040&&rune<=0x30ff)||(rune>=0x3400&&rune<=0x9fff)||(rune>=0xac00&&rune<=0xd7af)){weight+=1.5;}
        else if(rune>=0x1f300&&rune<=0x1faff){weight+=2.5;}
        else if(rune<=0x7f||rune>=0xc0&&rune<=0x24f){weight+=0.25;}
        else {weight+=1.75;}
      }
      total+=math.max(1,weight.round());
    }
    return total;
  }
  /// Injectable page reader enables regression tests without making real GETs.
  static Future<Map<String,dynamic>> readMemoryPages(String conversation,
      Future<Map<String,dynamic>> Function(String cursor) request,bool Function() current,
      {Future<void> Function()? pause,
      Future<Map<String,dynamic>> Function(List<Map<String,dynamic>> items)? compare}) async {
    final items=<Map<String,dynamic>>[],seen=<String>{};
    var cursor='';
    for(var page=0;page<maxPages;page++) {
      if(!current()) return fail('document-changed',observed:items.length);
      Map<String,dynamic> response;
      try {response=await request(cursor);} catch(_){return fail('request-error',observed:items.length);}
      if(!current()) return fail('document-changed',observed:items.length);
      if(response['ok']!=true) return {...response,'observedCount':items.length,'paginationComplete':false};
      final raw=response['items'];
      if(raw is! List || raw.length>pageSize) return fail('unknown-response-shape',observed:items.length);
      final next=<Map<String,dynamic>>[],pageIds=<String>{};
      for(final row in raw) {
        if(row is! Map<String,dynamic>) return fail('unknown-response-shape',observed:items.length);
        final value=row['id']??row['memory_id'];
        final id=value is String?value.toLowerCase():'';
        if(!id.startsWith('$conversation.') || !AndroidNativeEvidence.id(id.substring(conversation.length+1)) || seen.contains(id) || !pageIds.add(id)) {
          return fail('invalid-or-repeated-memory-id',observed:items.length);
        }
        next.add(row);
      }
      seen.addAll(pageIds);items.addAll(next);
      if(raw.length<pageSize) {
        if(response['more']==true) return fail('partial-memory-list',observed:items.length);
        final result=<String,dynamic>{'ok':true,'status':'complete','count':items.length,'observedCount':items.length,
          'paginationComplete':true,'savedTokenEstimate':estimateTokens(items),'baseline':true,
          'changed':false,'added':0,'removed':0,'updated':0,'quality':null};
        if(compare==null) return {...result,'schemaVersion':1,'comparisonAvailable':false,'comparisonStatus':'count-only'};
        if(!current()) return fail('document-changed',observed:items.length);
        final comparison=await compare(items);
        if(!current()) return fail('document-changed',observed:items.length);
        if(comparison['ok']!=true) {
          // Verified count is still useful when text shape or private baseline
          // storage cannot support a comparison. Never invent a comparison.
          return {...result,'schemaVersion':1,'baseline':true,'comparisonAvailable':false,'comparisonStatus':'comparison-storage-unavailable'};
        }
        return {...result,'schemaVersion':1,'comparisonAvailable':true,'comparisonStatus':'complete',...comparison};
      }
      cursor=pageIds.last;
      if(page+1<maxPages) await (pause?.call()??Future<void>.delayed(const Duration(milliseconds:350)));
    }
    return fail('memory-page-safety-limit',observed:items.length);
  }
  static Future<Object?> _jsonBody(HttpClientResponse response,bool Function() current) async {
    if(response.contentLength>maxBody) throw const FormatException('Response limit');
    final bytes=<int>[];
    await for(final chunk in response) {
      if(!current()) throw StateError('Document changed');
      if(bytes.length+chunk.length>maxBody) throw const FormatException('Response limit');
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes));
  }
  static int _retry(HttpClientResponse response) {
    final raw=response.headers.value('retry-after')??'';
    final seconds=int.tryParse(raw);
    if(seconds!=null)return math.min(1800000,math.max(60000,seconds*1000));
    try {return math.min(1800000,math.max(60000,HttpDate.parse(raw).millisecondsSinceEpoch-DateTime.now().millisecondsSinceEpoch));}catch(_){return 300000;}
  }
  Future<Map<String,dynamic>> memory(Map<String,dynamic> request,bool Function() current,
      Future<Map<String,dynamic>> Function(String scope,String conversation,Map<String,String> fingerprints) compare) async {
    final conversation=AndroidNativeEvidence.normalizedId(request['conversationId']);
    final token=request['authToken'];
    final now=DateTime.now().millisecondsSinceEpoch;
    final scope=bearerScope(token,now),quality=request['qualityRequested']==true;
    if(scope==null||scope!=request['accountScope']||request['manual'] is! bool||
        request['qualityRequested'] is! bool||(!quality&&request['manual']!=true)||!current()) {
      return fail('invalid-chat-or-auth');
    }
    final key=sha256.convert(utf8.encode('$scope:$conversation')).toString();
    final until=_cooldowns[key]??0;
    if(until>now)return fail('cooldown',retry:until-now);
    if(!_memoryInFlight.add(key))return fail('already-checking');
    final client=HttpClient()..connectionTimeout=const Duration(seconds:8);
    var expired=false;
    final timer=Timer(const Duration(seconds:20),(){expired=true;client.close(force:true);});
    bool active()=>!expired&&current();
    Map<String,dynamic> result;
    try {
      result=await readMemoryPages(conversation,(cursor) async {
        if(!active())return fail('document-changed');
        final uri=Uri.https('prod.nd-api.com','/conversations/$conversation/memories',{'include_import_status':'true',if(cursor.isNotEmpty)'last_id':cursor});
        final req=await client.getUrl(uri);
        req.followRedirects=false;
        req.headers.set(HttpHeaders.authorizationHeader,'Bearer $token');
        req.headers.set(HttpHeaders.acceptHeader,'application/json, text/plain, */*');
        req.headers.set('x-app-id','spicychat');req.headers.set('x-platform','WEB');req.headers.set('x-platform-os','DESKTOP');
        final version=request['appVersion'];
        if(version is String&&RegExp(r'^[\w.\-]{1,32}$').hasMatch(version))req.headers.set('x-app-version',version);
        final response=await req.close();
        final code=response.statusCode;
        if(code!=200)return fail(code==401?'auth-rejected':code==403?'access-denied':code==429?'rate-limited':code>=500?'server-unavailable':'http-failed',httpStatus:code,retry:code==429?_retry(response):code==401||code==403?300000:0);
        final json=await _jsonBody(response,active);
        final data=json is Map?json['data']:null;
        final rows=json is List?json:json is Map&&json['memories'] is List?json['memories']:data is Map&&data['memories'] is List?data['memories']:data is List?data:null;
        return {'ok':true,'items':rows,'more':(json is Map&&json['has_more']==true)||(data is Map&&data['has_more']==true)};
      },active,compare:(items) async {
        // Only a verified complete snapshot reaches this callback. Never
        // persist raw Memory text, identifiers, bearer tokens or response data.
        if(!quality) return {'ok':true,'comparisonAvailable':false,'baseline':true};
        final fingerprints=memoryFingerprints(scope,items);
        if(fingerprints==null||!active()) return fail('baseline-storage-error');
        final result=await compare(scope,conversation,fingerprints);
        if(result['ok']!=true) return result;
        return {...result,'quality':result['changed']==true?memoryQuality(items):null};
      });
    } on TimeoutException {result=fail('timeout');}
    catch(_){result=fail('request-error');}
    finally {timer.cancel();client.close(force:true);_memoryInFlight.remove(key);}
    if(expired){result=fail('timeout');}
    else if(!current()){result=fail('document-changed');}
    var delay=60000;
    if(result['ok']==true){_failures.remove(key);}else{
      final n=math.min(6,(_failures[key]??0)+1);_failures[key]=n;
      delay=math.max(result['retryAfterMs'] as int? ?? 0,math.min(1800000,60000*(1<<(n-1))));
    }
    _cooldowns[key]=DateTime.now().millisecondsSinceEpoch+delay;
    while(_cooldowns.length>200){final first=_cooldowns.keys.first;_cooldowns.remove(first);_failures.remove(first);}
    final compared = quality && result['comparisonAvailable']==true && result['baseline']!=true;
    return {...result,'schemaVersion':1,'comparisonAvailable':compared,'comparisonStatus':!quality?'count-only':compared?'complete':result['baseline']==true?'initial-or-unavailable':'comparison-storage-unavailable',if(!compared)...{'changed':null,'added':null,'removed':null,'updated':null},'retryAfterMs':result['ok']==true?0:delay};
  }

  // Reuse the exact public avatar URL policy from the reviewed QoL reader.
  // No bearer, cookies, redirects, arbitrary hosts, or user-selected endpoint.
  static bool personaRoute(Uri uri) => !uri.queryParameters.containsKey('dsPersonaRefresh') &&
      (RegExp(r'^/personas/?$',caseSensitive:false).hasMatch(uri.path)||
       RegExp(r'^/personas/create/?$',caseSensitive:false).hasMatch(uri.path)||
       (uri.pathSegments.length==3&&uri.pathSegments[0]=='personas'&&uri.pathSegments[1]=='edit'&&AndroidNativeEvidence.id(uri.pathSegments[2])));
  static Uri? personaAvatarUri(Object? raw) {
    if(raw is! String||raw.length>1000||raw.contains('..')||raw.contains('%')||raw.contains('\\')) return null;
    final uri=Uri.tryParse(raw);
    if(uri==null||uri.scheme!='https'||uri.userInfo.isNotEmpty||uri.port!=443||uri.hasFragment||
        !const {'cdn.nd-api.com','spicychat.ai','www.spicychat.ai'}.contains(uri.host)||
        !RegExp(r'^/avatars/[A-Za-z0-9._/-]{1,250}\.(png|jpe?g|webp)$',caseSensitive:false).hasMatch(uri.path)||
        (uri.hasQuery&&!RegExp(r'^class=avatar\d{2,4}x\d{2,4}$').hasMatch(uri.query))) {
      return null;
    }
    return uri;
  }
  static bool personaAvatarMagic(String type,List<int> bytes) {
    bool prefix(List<int> p)=>bytes.length>=p.length&&List.generate(p.length,(i)=>bytes[i]==p[i]).every((v)=>v);
    if(type=='image/png') return prefix([137,80,78,71,13,10,26,10]);
    if(type=='image/jpeg') return bytes.length>=4&&prefix([255,216,255]);
    if(type=='image/webp') return bytes.length>=12&&prefix([82,73,70,70])&&bytes[8]==87&&bytes[9]==69&&bytes[10]==66&&bytes[11]==80;
    return false;
  }
  bool _avatarBusy=false;
  Future<Map<String,dynamic>> personaAvatar(Map<String,dynamic> request,bool Function() current) async {
    const limit=4*1024*1024;
    final uri=personaAvatarUri(request['url']);
    if(uri==null||!current()||_avatarBusy)return {'ok':false,'error':'Avatar unavailable'};
    _avatarBusy=true;
    final client=HttpClient()..connectionTimeout=const Duration(seconds:6);
    final timer=Timer(const Duration(seconds:9),()=>client.close(force:true));
    try {
      final req=await client.getUrl(uri);
      req.followRedirects=false;
      req.headers.set(HttpHeaders.acceptHeader,'image/png,image/jpeg,image/webp');
      final response=await req.close();
      final mime=(response.headers.value(HttpHeaders.contentTypeHeader)??'').split(';').first.trim().toLowerCase();
      if(response.statusCode!=200||!const {'image/png','image/jpeg','image/webp'}.contains(mime)||response.contentLength>limit) {
        return {'ok':false,'error':'Avatar unavailable'};
      }
      final bytes=<int>[];
      await for(final chunk in response) {
        if(!current()||bytes.length+chunk.length>limit)return {'ok':false,'error':'Avatar unavailable'};
        bytes.addAll(chunk);
      }
      if(!current()||!personaAvatarMagic(mime,bytes))return {'ok':false,'error':'Avatar unavailable'};
      return {'ok':true,'dataUrl':'data:$mime;base64,${base64Encode(bytes)}'};
    }catch(_){return {'ok':false,'error':'Avatar unavailable'};}
    finally{timer.cancel();client.close(force:true);_avatarBusy=false;}
  }

  static Map<String,dynamic> normalizeFavoriteResult(Object? json,Set<String> allowed) {
    if(json is! Map || json['results'] is! List || (json['results'] as List).length!=1)return {'ok':false,'error':'Invalid search response'};
    final result=(json['results'] as List).first;
    if(result is! Map || result['error']!=null || result['hits'] is! List || (result['hits'] as List).length>40)return {'ok':false,'error':'Invalid search response'};
    final found=result['found'];
    if(found is! int || found<0 || found>allowed.length || found!=(result['hits'] as List).length)return {'ok':false,'error':'Incomplete public search result'};
    final bots=<Map<String,dynamic>>[],seen=<String>{};
    for(final hit in result['hits'] as List) {
      final doc=hit is Map?hit['document']:null;
      if(doc is! Map) return {'ok':false,'error':'Invalid search document'};
      final rawId=doc['character_id'];
      if(!AndroidNativeEvidence.id(rawId))return {'ok':false,'error':'Unexpected search identity'};
      final mid=(rawId as String).toLowerCase();
      if(!allowed.contains(mid)||!seen.add(mid))return {'ok':false,'error':'Unexpected search identity'};
      final rawTags=doc['tags'];
      final tags=rawTags is List?rawTags:rawTags is String?rawTags.split(RegExp(r'[,\n]')):const [];
      final cleanTags=tags.map((v)=>v is String?v:v is Map?(v['name']??v['label']??v['tag']??v['title']):null).whereType<String>().map((v)=>v.trim()).where((v)=>v.isNotEmpty&&v.length<=120).toSet().take(45).toList();
      final clip=AndroidNativeEvidence.clip;
      bots.add({'id':mid.toLowerCase(),'name':clip(doc['name']??doc['title'],250),'title':clip(doc['title'],1200),
        'creator':clip(doc['creator_username'],150),'description':clip(doc['description']??doc['tagline']??doc['short_description']??doc['shortDescription'],1800),
        'tags':cleanTags,'image':clip(doc['avatar_url'],1000),'visibility':clip(doc['visibility'],60),'isNSFW':doc['is_nsfw']==true});
    }
    // A missing document is only absent from this public search result. The
    // calling recovery UI retains membership and does not infer deletion.
    return {'ok':true,'bots':bots};
  }
  Future<Map<String,dynamic>> favorites(Map<String,dynamic> request,bool Function() current) async {
    final raw=request['ids'];
    if(raw is! List || raw.isEmpty || raw.length>40 || raw.any((v)=>!AndroidNativeEvidence.id(v)) || !current())return {'ok':false,'error':'Invalid Favorites batch'};
    if(_favoriteBusy)return {'ok':false,'error':'Favorites search busy'};
    _favoriteBusy=true;
    final allowed=raw.cast<String>().map((v)=>v.toLowerCase()).toSet();
    final filter="application_ids:spicychat && character_id:[${allowed.map((id)=>"'$id'").join(',')}] && type:STANDARD";
    final client=HttpClient()..connectionTimeout=const Duration(seconds:8);
    final timer=Timer(const Duration(milliseconds:12500),()=>client.close(force:true));
    try {
      // URL/key are extracted only from the exact pinned QoL public-index config
      // at patch time. Never accept these from a page or send login credentials.
      final req=await client.postUrl(Uri.parse(r'''https://ts-lb.nd-api.com/multi_search'''));
      req.followRedirects=false;
      req.headers.set(HttpHeaders.acceptHeader,'application/json');
      req.headers.set(HttpHeaders.contentTypeHeader,'text/plain');
      req.headers.set('X-TYPESENSE-API-KEY',r'''STHKtT6jrC5z1IozTJHIeSN4qN9oL1s3''');
      req.write(jsonEncode({'searches':[{'collection':'public_characters_alias','q':'*','query_by':'name','filter_by':filter,'per_page':40,'page':1,'highlight_fields':'none'}]}));
      final response=await req.close();
      if(response.statusCode!=200)return {'ok':false,'status':response.statusCode,'error':'Public index request failed'};
      final json=await _jsonBody(response,current);
      return current()?normalizeFavoriteResult(json,allowed):{'ok':false,'error':'Document changed'};
    }catch(_){return {'ok':false,'error':'Public index unavailable; no membership changed'};}
    finally {timer.cancel();client.close(force:true);_favoriteBusy=false;}
  }
}
