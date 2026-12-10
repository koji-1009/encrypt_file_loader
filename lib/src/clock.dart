import 'package:flutter/foundation.dart' show visibleForTesting;

DateTime Function() _clock = DateTime.now;

/// The current time, which the loader compares with expiry times and which
/// sources add their lifetimes to.
DateTime now() => _clock();

/// Replaces the clock of [now]. Tests set it back to [DateTime.now].
@visibleForTesting
set clock(DateTime Function() value) => _clock = value;
