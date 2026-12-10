import 'package:meta/meta.dart';
import 'package:sodium/sodium.dart';

import 'wordlist.dart';

/// Configuration for CSPRNG character-based password generation.
@immutable
class PasswordGenOptions {
  const PasswordGenOptions({
    this.length = 20,
    this.uppercase = true,
    this.lowercase = true,
    this.digits = true,
    this.symbols = true,
    this.avoidAmbiguous = false,
  }) : assert(length >= 8 && length <= 128);

  final int length;
  final bool uppercase;
  final bool lowercase;
  final bool digits;
  final bool symbols;
  final bool avoidAmbiguous;

  PasswordGenOptions copyWith({
    int? length,
    bool? uppercase,
    bool? lowercase,
    bool? digits,
    bool? symbols,
    bool? avoidAmbiguous,
  }) {
    return PasswordGenOptions(
      length: length ?? this.length,
      uppercase: uppercase ?? this.uppercase,
      lowercase: lowercase ?? this.lowercase,
      digits: digits ?? this.digits,
      symbols: symbols ?? this.symbols,
      avoidAmbiguous: avoidAmbiguous ?? this.avoidAmbiguous,
    );
  }
}

/// Configuration for CSPRNG passphrase generation.
@immutable
class PassphraseGenOptions {
  const PassphraseGenOptions({
    this.wordCount = 5,
    this.separator = '-',
    this.capitalize = true,
    this.includeNumber = true,
  }) : assert(wordCount >= 3 && wordCount <= 12);

  final int wordCount;
  final String separator;
  final bool capitalize;
  final bool includeNumber;

  PassphraseGenOptions copyWith({
    int? wordCount,
    String? separator,
    bool? capitalize,
    bool? includeNumber,
  }) {
    return PassphraseGenOptions(
      wordCount: wordCount ?? this.wordCount,
      separator: separator ?? this.separator,
      capitalize: capitalize ?? this.capitalize,
      includeNumber: includeNumber ?? this.includeNumber,
    );
  }
}

/// CSPRNG Password & Passphrase generator backed exclusively by libsodium randombytes.
/// Never uses `dart:math` Random().
class PasswordGenerator {
  PasswordGenerator(this._random);

  final Randombytes _random;

  static const String _upperAll = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  static const String _upperClear = 'ABCDEFGHJKLMNPQRSTUVWXYZ'; // no I, O
  static const String _lowerAll = 'abcdefghijklmnopqrstuvwxyz';
  static const String _lowerClear = 'abcdefghijkmnopqrstuvwxyz'; // no l
  static const String _digitsAll = '0123456789';
  static const String _digitsClear = '23456789'; // no 0, 1
  static const String _symbolsAll = '!@#\$%^&*()-_=+[]{}|;:,.<>?';
  static const String _symbolsClear = '!@#\$%^&*-_=+?';

  /// Generates a password using libsodium unbiased uniform CSPRNG.
  String generatePassword(PasswordGenOptions options) {
    final length = options.length.clamp(8, 128);
    final pools = <String>[];

    if (options.uppercase) {
      pools.add(options.avoidAmbiguous ? _upperClear : _upperAll);
    }
    if (options.lowercase) {
      pools.add(options.avoidAmbiguous ? _lowerClear : _lowerAll);
    }
    if (options.digits) {
      pools.add(options.avoidAmbiguous ? _digitsClear : _digitsAll);
    }
    if (options.symbols) {
      pools.add(options.avoidAmbiguous ? _symbolsClear : _symbolsAll);
    }

    // Fallback to lowercase if caller turned off all sets.
    if (pools.isEmpty) {
      pools.add(options.avoidAmbiguous ? _lowerClear : _lowerAll);
    }

    final combined = pools.join();
    final chars = <String>[];

    // Guarantee at least one character from each enabled pool.
    for (final pool in pools) {
      if (chars.length < length) {
        chars.add(pool[_random.uniform(pool.length)]);
      }
    }

    // Fill remaining positions from the combined pool.
    while (chars.length < length) {
      chars.add(combined[_random.uniform(combined.length)]);
    }

    // Unbiased Fisher-Yates shuffle using libsodium uniform().
    for (var i = chars.length - 1; i > 0; i--) {
      final j = _random.uniform(i + 1);
      final tmp = chars[i];
      chars[i] = chars[j];
      chars[j] = tmp;
    }

    return chars.join();
  }

  /// Generates a memorable passphrase using libsodium CSPRNG over [talachabiWordlist].
  String generatePassphrase(PassphraseGenOptions options) {
    final count = options.wordCount.clamp(3, 12);
    final words = <String>[];

    for (var i = 0; i < count; i++) {
      var word = talachabiWordlist[_random.uniform(talachabiWordlist.length)];
      if (options.capitalize && word.isNotEmpty) {
        word = '${word[0].toUpperCase()}${word.substring(1)}';
      }
      words.add(word);
    }

    if (options.includeNumber && words.isNotEmpty) {
      final targetIdx = _random.uniform(words.length);
      final digit = _random.uniform(10);
      words[targetIdx] = '${words[targetIdx]}$digit';
    }

    return words.join(options.separator);
  }
}
