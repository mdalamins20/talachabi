import 'dart:typed_data';

/// Overwrites all bytes in [buffer] with zeros to minimize secret lifetime in RAM.
void zeroBytes(List<int> buffer) {
  for (var i = 0; i < buffer.length; i++) {
    buffer[i] = 0;
  }
}

/// Runs [action] with a mutable copy of [secret] and zeroes the buffer in `finally`.
T withZeroedBuffer<T>(Uint8List secret, T Function(Uint8List buf) action) {
  try {
    return action(secret);
  } finally {
    zeroBytes(secret);
  }
}

/// Constant-time byte array comparison to avoid timing side channels.
bool constantTimeEquals(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
