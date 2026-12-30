/// An owned byte snapshot of the access-relevant Windows descriptor fields.
/// Internal to the Windows save adapter; auditing ACEs are not queried.
final class WindowsAccessPolicy {
  WindowsAccessPolicy({
    required this.owner,
    required this.group,
    required this.dacl,
    required this.sacl,
    required this.control,
  });

  final List<int> owner;
  final List<int> group;
  final List<List<int>>? dacl;
  final List<List<int>>? sacl;
  final int control;

  // SACL PRESENT, DEFAULTED, AUTO_INHERIT_REQ, AUTO_INHERITED, PROTECTED.
  static const saclControl = 0x2a30;
  // DACL PRESENT, DEFAULTED, AUTO_INHERIT_REQ, PROTECTED.
  static const daclControl = 0x110c;

  /// ReplaceFileW does not promise to preserve all access-SACL semantics.
  /// Reject even an empty non-null ACL. A null access SACL can still carry
  /// descriptor-wide SACL controls from policy outside the queried subset;
  /// those bits alone do not establish an access-SACL policy.
  /// In particular, do not try to rewrite mandatory labels.
  bool get supportedForReplacement => sacl == null;

  bool sameIdentities(WindowsAccessPolicy other) =>
      _sameBytes(owner, other.owner) && _sameBytes(group, other.group);

  bool sameAccessSacl(WindowsAccessPolicy other) {
    if (sacl == null || other.sacl == null) {
      return sacl == other.sacl;
    }
    return _sameAcl(sacl, other.sacl) &&
        control & saclControl == other.control & saclControl;
  }

  /// Accept only exact policy or the narrowly verified false-to-true AI normalization.
  /// AI is not protection: unprotected files remain subject to parent changes.
  bool preservedBy(WindowsAccessPolicy other) =>
      sameIdentities(other) &&
      (_sameAcl(dacl, other.dacl) || _duplicateInheritedAllows(other)) &&
      sameAccessSacl(other) &&
      control & daclControl == other.control & daclControl &&
      (control & 0x400 == 0 || other.control & 0x400 != 0);

  /// NTFS can initially create an unprotected legacy file with explicit-only
  /// allow ACEs which already equal its parent's grants. Applying the modern
  /// DACL API adds a second, inherited copy of those same grants and sets AI.
  /// Preserve every original ACE in its original order. The extra suffix must
  /// consist of an exact ordered copy of the complete original allow list,
  /// differing only in INHERITED_ACE. No new identity, access mask, deny ACE,
  /// protection change or arbitrary inheritance flag is accepted.
  bool _duplicateInheritedAllows(WindowsAccessPolicy other) {
    const autoInherited = 0x400;
    const protected = 0x1000;
    final before = dacl;
    final after = other.dacl;
    if (control & (autoInherited | protected) != 0 ||
        other.control & autoInherited == 0 ||
        before == null ||
        before.isEmpty ||
        after == null ||
        after.length != 2 * before.length) {
      return false;
    }
    for (var index = 0; index < before.length; index++) {
      final source = before[index];
      final copy = after[index + before.length];
      // ACCESS_ALLOWED_ACE, ordinary file flags. Native ACE bytes include
      // the full access mask and SID. Disallow undersized/malformed ACEs.
      if (source.length < 16 ||
          source[0] != 0 ||
          source[1] != 0 ||
          source[2] + (source[3] << 8) != source.length ||
          !_sameBytes(after[index], source) ||
          copy.length != source.length ||
          copy[1] != 0x10) {
        return false;
      }
      for (var offset = 0; offset < source.length; offset++) {
        if (offset != 1 && copy[offset] != source[offset]) {
          return false;
        }
      }
    }
    return true;
  }
}

bool _sameAcl(List<List<int>>? left, List<List<int>>? right) {
  if (left == null || right == null) {
    return left == right;
  }
  if (left.length != right.length) {
    return false;
  }
  for (var i = 0; i < left.length; i++) {
    if (!_sameBytes(left[i], right[i])) {
      return false;
    }
  }
  return true;
}

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) {
    return false;
  }
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) {
      return false;
    }
  }
  return true;
}
