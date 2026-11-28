import 'package:flutter/foundation.dart';

/// Application version reported by the host platform bundle/package.
class AppVersion {
  final String versionName;
  final String buildNumber;

  const AppVersion({required this.versionName, required this.buildNumber});

  static const unknown = AppVersion(versionName: '', buildNumber: '');

  bool get isKnown => versionName.trim().isNotEmpty;

  SemanticVersion? get semanticVersion => SemanticVersion.tryParse(versionName);

  String get displayLabel {
    final trimmedVersion = versionName.trim();
    if (trimmedVersion.isEmpty) return '未知版本';
    final trimmedBuild = buildNumber.trim();
    if (trimmedBuild.isEmpty) return 'v$trimmedVersion';
    return 'v$trimmedVersion ($trimmedBuild)';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppVersion &&
            other.versionName == versionName &&
            other.buildNumber == buildNumber;
  }

  @override
  int get hashCode => Object.hash(versionName, buildNumber);
}

/// Parsed semantic version supporting optional `v` prefix, prerelease tags,
/// and ignored `+build` metadata.
class SemanticVersion implements Comparable<SemanticVersion> {
  final int major;
  final int minor;
  final int patch;
  final List<String> prerelease;

  SemanticVersion({
    required this.major,
    required this.minor,
    required this.patch,
    List<String> prerelease = const [],
  }) : prerelease = List.unmodifiable(prerelease);

  String get normalized => prerelease.isEmpty
      ? '$major.$minor.$patch'
      : '$major.$minor.$patch-${prerelease.join('.')}';

  static SemanticVersion? tryParse(String raw) {
    var input = raw.trim();
    if (input.isEmpty) return null;
    if (input.startsWith('v') || input.startsWith('V')) {
      input = input.substring(1).trim();
    }
    final plusIndex = input.indexOf('+');
    if (plusIndex >= 0) {
      input = input.substring(0, plusIndex);
    }
    if (input.isEmpty) return null;

    final dashIndex = input.indexOf('-');
    final corePart = dashIndex >= 0 ? input.substring(0, dashIndex) : input;
    final prereleasePart =
        dashIndex >= 0 ? input.substring(dashIndex + 1) : null;

    final coreSegments = corePart.split('.');
    if (coreSegments.length != 3) return null;
    final major = _parseNonNegativeInt(coreSegments[0]);
    final minor = _parseNonNegativeInt(coreSegments[1]);
    final patch = _parseNonNegativeInt(coreSegments[2]);
    if (major == null || minor == null || patch == null) return null;

    final prereleaseSegments = <String>[];
    if (prereleasePart != null) {
      if (prereleasePart.isEmpty) return null;
      final parts = prereleasePart.split('.');
      for (final part in parts) {
        if (part.isEmpty || !RegExp(r'^[0-9A-Za-z-]+$').hasMatch(part)) {
          return null;
        }
        prereleaseSegments.add(part);
      }
    }

    return SemanticVersion(
      major: major,
      minor: minor,
      patch: patch,
      prerelease: prereleaseSegments,
    );
  }

  static int? _parseNonNegativeInt(String segment) {
    if (!RegExp(r'^[0-9]+$').hasMatch(segment)) return null;
    if (segment.length > 1 && segment.startsWith('0')) return null;
    return int.tryParse(segment);
  }

  bool isNewerThan(SemanticVersion other) => compareTo(other) > 0;

  @override
  int compareTo(SemanticVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);

    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    // Normal release has higher precedence than a pre-release on the same core.
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;

    final minLength = prerelease.length < other.prerelease.length
        ? prerelease.length
        : other.prerelease.length;
    for (var i = 0; i < minLength; i += 1) {
      final comparison = _comparePrereleaseSegment(
        prerelease[i],
        other.prerelease[i],
      );
      if (comparison != 0) return comparison;
    }
    return prerelease.length.compareTo(other.prerelease.length);
  }

  static int _comparePrereleaseSegment(String a, String b) {
    final aInt = int.tryParse(a);
    final bInt = int.tryParse(b);
    if (aInt != null && bInt != null) {
      return aInt.compareTo(bInt);
    }
    // Numeric identifiers always have lower precedence than non-numeric ones.
    if (aInt != null) return -1;
    if (bInt != null) return 1;
    return a.compareTo(b);
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SemanticVersion &&
            other.major == major &&
            other.minor == minor &&
            other.patch == patch &&
            listEquals(other.prerelease, prerelease);
  }

  @override
  int get hashCode => Object.hash(
        major,
        minor,
        patch,
        Object.hashAll(prerelease),
      );

  @override
  String toString() => normalized;
}

/// Metadata for a newer GitHub release that can be opened in the browser.
class AppReleaseInfo {
  final String tagName;
  final SemanticVersion version;
  final Uri releaseUri;

  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.releaseUri,
  });

  String get displayVersion => 'v${version.normalized}';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppReleaseInfo &&
            other.tagName == tagName &&
            other.version == version &&
            other.releaseUri == releaseUri;
  }

  @override
  int get hashCode => Object.hash(tagName, version, releaseUri);
}

enum UpdateCheckStatus { updateAvailable, upToDate, failed }

class UpdateCheckResult {
  final UpdateCheckStatus status;
  final AppReleaseInfo? release;
  final String? errorMessage;

  const UpdateCheckResult._({
    required this.status,
    this.release,
    this.errorMessage,
  });

  const UpdateCheckResult.updateAvailable(AppReleaseInfo release)
      : this._(status: UpdateCheckStatus.updateAvailable, release: release);

  const UpdateCheckResult.upToDate()
      : this._(status: UpdateCheckStatus.upToDate);

  const UpdateCheckResult.failed(String message)
      : this._(status: UpdateCheckStatus.failed, errorMessage: message);
}
