/// Strict three-part version with an optional build number.
///
/// Only plain `major.minor.patch` and `major.minor.patch+build` are accepted;
/// prerelease suffixes are rejected so an update feed cannot silently inject an
/// unintended channel.
class SemVer implements Comparable<SemVer> {
  const SemVer(this.major, this.minor, this.patch, [this.build = 0]);

  final int major;
  final int minor;
  final int patch;
  final int build;

  static final RegExp _pattern = RegExp(
    r'^(\d{1,5})\.(\d{1,5})\.(\d{1,5})(?:\+(\d{1,9}))?$',
  );

  static SemVer? tryParse(String input) {
    final text = input.trim().replaceFirst(RegExp(r'^v'), '');
    final match = _pattern.firstMatch(text);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = int.tryParse(match.group(3)!);
    final build = int.tryParse(match.group(4) ?? '0') ?? 0;
    if (major == null || minor == null || patch == null) return null;
    return SemVer(major, minor, patch, build);
  }

  String get base => '$major.$minor.$patch';

  @override
  String toString() => build > 0 ? '$base+$build' : base;

  @override
  int compareTo(SemVer other) {
    final base = _compareBase(other);
    if (base != 0) return base;
    return build.compareTo(other.build);
  }

  int _compareBase(SemVer other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool isNewerThan(SemVer other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is SemVer &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch &&
      other.build == build;

  @override
  int get hashCode => Object.hash(major, minor, patch, build);
}
