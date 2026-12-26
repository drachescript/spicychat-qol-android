/// Metadata policy for the future independent APK channels. The caller must
/// obtain metadata from the trusted release feed and verify the actual APK.
enum AndroidReleaseChannel { stable, development }

class AndroidChannelArtifact {
  static const developmentManifest =
      'https://spicychatqol.drache.uk/android/development/manifest.json';
  static const returnManifest =
      'https://spicychatqol.drache.uk/android/development-return/manifest.json';
  /// The latest feed may advance past a previously installed development code.
  /// A per-code feed can preserve that build's verified recovery path.
  static String returnManifestForCode(int code) {
    if (code <= 0 || code > 2100000000) {
      throw ArgumentError.value(code, 'code');
    }
    return 'https://spicychatqol.drache.uk/android/development-return/$code/manifest.json';
  }

  static const packageId = 'uk.drache.spicychatqol';
  static const repository =
      'https://github.com/drachescript/spicychat-qol-android';
  static final _stable = RegExp(r'^\d+\.\d+\.\d+$');
  static final _dev = RegExp(r'^\d+\.\d+\.\d+-dev\.[1-9]\d*$');

  final AndroidReleaseChannel channel;
  final String versionName;
  final int versionCode;
  final String tag;
  final String apkUrl;
  final String sha256;
  final bool isReturnBuild;
  final Set<int> verifiedReturnFromCodes;
  final String? switchPeerVersionName;

  const AndroidChannelArtifact._(this.channel, this.versionName,
      this.versionCode, this.tag, this.apkUrl, this.sha256, this.isReturnBuild, this.verifiedReturnFromCodes, this.switchPeerVersionName);

  static AndroidReleaseChannel? installedChannel(String version) {
    if (_dev.hasMatch(version)) return AndroidReleaseChannel.development;
    if (_stable.hasMatch(version)) return AndroidReleaseChannel.stable;
    return null;
  }

  static AndroidChannelArtifact parse(Map<String, dynamic> json,
      {required AndroidReleaseChannel expected, bool returnBuild = false}) {
    final name = json['versionName'];
    final code = json['versionCode'];
    final tag = json['tag'];
    final url = json['apkUrl'];
    final hash = json['sha256'];
    final schema = json['schemaVersion'];
    if ((schema != 1 && schema != 2) ||
        json['available'] != true ||
        json['channel'] != expected.name ||
        json['packageId'] != packageId ||
        json['deviceCompatibilityVerified'] != true ||
        name is! String || installedChannel(name) != expected ||
        code is! int || code < 1 || code > 2100000000 ||
        tag is! String || url is! String ||
        hash is! String || !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('Unverified or invalid channel metadata.');
    }
    // Schema 2 permits equal codes ONLY for an exact reciprocal, device-tested
    // stable/development pair. Legacy manifests remain strictly increasing.
    final peer = json['switchPeerVersionName'];
    if (schema == 2 &&
        (peer is! String ||
         installedChannel(peer) == null ||
         installedChannel(peer) == expected ||
         json['sameCodeSwitchVerified'] != true ||
         (expected == AndroidReleaseChannel.stable && !returnBuild))) {
      throw const FormatException('Invalid or unverified same-code switch pair.');
    }
    final verifiedCodes = <int>{};
    if (returnBuild) {
      final rawCodes = json['verifiedReturnFromCodes'];
      if (rawCodes is! List || rawCodes.isEmpty || rawCodes.length > 128 ||
          rawCodes.any((v) => v is! int || v <= 0 || v > code || (v == code && schema != 2))) {
        throw const FormatException('Return compatibility must identify tested development build codes.');
      }
      verifiedCodes.addAll(rawCodes.cast<int>());
      if (expected != AndroidReleaseChannel.stable ||
          json['returnCompatible'] != true ||
          !RegExp(r'^v\d+\.\d+\.\d+-return\.[1-9]\d*$').hasMatch(tag) ||
          !tag.startsWith('v$name-return.')) {
        throw const FormatException('Stable return build is not verified.');
      }
    } else if (tag != 'v$name') {
      throw const FormatException('Channel release tag mismatch.');
    }
    if (url != '$repository/releases/download/$tag/SpicyChat-QOL-Android-$tag.apk') {
      throw const FormatException('Unexpected channel APK source.');
    }
    return AndroidChannelArtifact._(expected, name, code, tag, url,
        hash.toLowerCase(), returnBuild, Set.unmodifiable(verifiedCodes),
        schema == 2 ? peer as String : null);
  }

  static void requireSafeDevelopmentCandidate({
    required AndroidChannelArtifact candidate,
    required AndroidChannelArtifact recovery,
    required int installedCode,
  }) {
    if (installedCode <= 0 ||
        candidate.channel != AndroidReleaseChannel.development ||
        recovery.channel != AndroidReleaseChannel.stable ||
        !recovery.isReturnBuild ||
        !recovery.verifiedReturnFromCodes.contains(candidate.versionCode) ||
        (candidate.switchPeerVersionName != null &&
         !candidate.isReciprocalSwitchPair(recovery)) ||
        (recovery.versionCode <= candidate.versionCode &&
         !candidate.isReciprocalSwitchPair(recovery)) ||
        recovery.versionCode < installedCode ||
        (recovery.versionCode == installedCode &&
         !candidate.isReciprocalSwitchPair(recovery))) {
      throw const FormatException(
          'No newer verified stable return build is available.');
    }
  }

  bool isReciprocalSwitchPair(AndroidChannelArtifact other) =>
      versionCode == other.versionCode &&
      channel != other.channel &&
      switchPeerVersionName == other.versionName &&
      other.switchPeerVersionName == versionName &&
      (isReturnBuild || other.isReturnBuild);

  bool canReturnFrom(int installedCode, {String? installedVersion}) => isReturnBuild &&
      verifiedReturnFromCodes.contains(installedCode) &&
      (canInstallOver(installedCode) ||
       (installedVersion != null && canInstallFrom(installedCode, installedVersion)));

  bool canInstallFrom(int installedCode, String installedVersion) =>
      canInstallOver(installedCode) ||
      (installedCode > 0 && versionCode == installedCode &&
       switchPeerVersionName == installedVersion &&
       installedChannel(installedVersion) != null &&
       installedChannel(installedVersion) != channel);

  bool canInstallOver(int installedCode) =>
      installedCode > 0 && versionCode > installedCode;
}
