/// Pure planning contracts. These do not authorize native bridge access or
/// execute any extension. Admission and isolation require separate verification.
enum ExtensionUpdateChannel { stable, prerelease, main }

class ExtensionSource {
  final String owner;
  final String repository;
  const ExtensionSource._(this.owner, this.repository);

  static final _name = RegExp(r'^[A-Za-z0-9_.-]{1,100}$');

  factory ExtensionSource.fromGitHub(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || uri.scheme != 'https' || uri.host != 'github.com' ||
        uri.userInfo.isNotEmpty || uri.hasPort || uri.hasQuery || uri.hasFragment ||
        uri.pathSegments.length != 2) {
      throw const FormatException('Enter an HTTPS GitHub repository URL.');
    }
    final owner = uri.pathSegments[0];
    final rawRepo = uri.pathSegments[1];
    final repo = rawRepo.endsWith('.git')
        ? rawRepo.substring(0, rawRepo.length - 4) : rawRepo;
    if (!_name.hasMatch(owner) || !_name.hasMatch(repo) ||
        [owner, repo].any((s) => s == '.' || s == '..')) {
      throw const FormatException('Invalid GitHub repository identity.');
    }
    return ExtensionSource._(owner.toLowerCase(), repo.toLowerCase());
  }

  String get identity => '$owner/$repository';
}

class ExtensionHostPolicy {
  static const officialRegistry =
      'https://spicychatqol.drache.uk/official-extensions.json';
  static const checkInterval = Duration(hours: 12);
  static const unofficialWarning =
      'This extension is not officially supported or reviewed by '
      'DragonScript/DragonGRaf. Only install GitHub projects and developers '
      'you trust. Untrusted or incompatible extensions may interfere with '
      'SpicyChat, conflict with other extensions, corrupt settings or data, '
      'compromise privacy, or cause performance and stability issues. '
      'Future updates can introduce additional risks. Install at your own risk.';

  static bool updateDue({
    required bool installed,
    required bool automaticUpdates,
    required DateTime now,
    DateTime? lastSuccessfulCheck,
  }) {
    if (!installed || !automaticUpdates) return false;
    if (lastSuccessfulCheck == null) return true;
    // A clock rollback must not permanently suppress checks.
    final elapsed = now.difference(lastSuccessfulCheck);
    return elapsed.isNegative || elapsed >= checkInterval;
  }

  static bool requiresApproval({
    required bool previouslyApproved,
    required bool sameSource,
    required Set<String> previousPermissions,
    required Set<String> requestedPermissions,
  }) => !previouslyApproved || !sameSource ||
      !previousPermissions.containsAll(requestedPermissions);
}

/// Resolve one active implementation, not all compatible implementations.
/// The host supplies verified, enabled candidates; extension self-claims are
/// not sufficient. Unknown preferences fall back deterministically.
String? chooseFeatureOwner({
  required Set<String> availableOwners,
  String? preferredOwner,
  String? builtinOwner,
}) {
  if (preferredOwner != null && availableOwners.contains(preferredOwner)) {
    return preferredOwner;
  }
  if (builtinOwner != null && availableOwners.contains(builtinOwner)) {
    return builtinOwner;
  }
  final ordered = availableOwners.toList()..sort();
  return ordered.isEmpty ? null : ordered.first;
}
