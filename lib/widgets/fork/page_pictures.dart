// Fork-owned: frees the reader's page pictures once nothing holds them.

/// The page pictures a reader has made, freed as soon as nothing holds them.
///
/// A full-screen picture of the page is tens of megabytes of graphics memory
/// that Dart's collector cannot see, so a picture the reader let go of (a
/// page pictured again, an old turn-back picture pushed out) waited for a
/// collection that rarely came. After a few turns the app ran short of
/// memory and every turn slowed. The reader keeps its pictures in upstream's
/// fields and drops them in many places; rather than hook each one, every
/// new picture frees the ones none of those fields hold.
///
/// A picture is never freed in its first [grace]: a turn holds the one it
/// just made in a local for up to 700 ms before it lands in a field. Kept
/// short, since quick turns make two or three full-screen pictures a second.
class ForkPagePictures<T extends Object> {
  ForkPagePictures(
    this._free, {
    this.grace = const Duration(seconds: 2),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final void Function(T picture) _free;
  final Duration grace;
  final DateTime Function() _clock;
  final List<(T, DateTime)> _made = [];

  int get length => _made.length;

  /// Frees the pictures [holds] no longer claims, then keeps [picture].
  void add(T picture, bool Function(T picture) holds) {
    sweep(holds);
    _made.add((picture, _clock()));
  }

  /// Frees every picture past its [grace] that [holds] does not claim.
  void sweep(bool Function(T picture) holds) {
    final now = _clock();
    _made.removeWhere((entry) {
      final (picture, at) = entry;
      if (now.difference(at) < grace || holds(picture)) return false;
      _free(picture);
      return true;
    });
  }

  /// The reader is closing: frees them all.
  void freeAll() {
    for (final (picture, _) in _made) {
      _free(picture);
    }
    _made.clear();
  }
}

/// The picture of the page a closing book shows in place of its web view.
///
/// Only a reference: [ForkPagePictures] owns every picture and frees it, so
/// nothing here does. Freeing one here as well freed it twice, and the error
/// stopped the rest of the reader's clean-up.
class ForkClosePicture<T extends Object> {
  T? image;
  String? _cfi;
  int _looks = -1;
  bool _outdated = false;

  /// [picture] shows the page at [cfi] with the look numbered [looks].
  void put(T picture, String? cfi, int looks) {
    image = picture;
    _cfi = cfi;
    _looks = looks;
    _outdated = false;
  }

  /// The page is about to be pictured again only because its highlight
  /// boxes settled, which takes half a second. [picture] (or the one held)
  /// still serves a close until then; [looks] is the look after the change.
  void carry(T? picture, String? cfi, int looks) {
    final kept = picture ?? ready(cfi, looks - 1);
    if (kept == null) return;
    put(kept, cfi, looks);
    _outdated = true;
  }

  /// The picture, if it is of the page at [cfi] looking as it does now.
  T? ready(String? cfi, int looks) =>
      cfi != null && cfi == _cfi && looks == _looks ? image : null;

  /// Whether the page still has to be pictured.
  bool wants(String? cfi, int looks) =>
      cfi != null && (_outdated || ready(cfi, looks) == null);
}

/// Whether a turn's picture of the page it landed on, taken leaving the
/// page at [from], still shows the page now at [now]: the turn did land
/// elsewhere ([from] is not [now], so it was not laid back down) and the
/// page's look has not changed since ([looksThen] and [looksNow] count
/// those changes), and the page has moved at most once since, for that
/// turn ([movesSince]): a jump or another turn after it lands elsewhere.
bool forkLandingPictureFits({
  required String from,
  required String? now,
  required int looksThen,
  required int looksNow,
  required int movesSince,
}) => now != null && now != from && looksThen == looksNow && movesSince <= 1;

/// Whether a finger landing now is held for a drag after the turn still
/// settling, rather than dropped (upstream drops it, and a quick swipe then
/// changed the page without a turn drawn).
bool forkSwipeWaitsForTurn({
  required bool curlOn,
  required bool curling,
  required bool selecting,
}) => curlOn && curling && !selecting;

/// How long a swipe waits for the turn before it to end before giving up.
const forkSwipeTurnWait = Duration(seconds: 1);
