import 'dart:async';

/// Manages the rolling buffer of invisible gesture tokens on the Decoy screen.
/// Resets silently after [timeout] of inactivity.
class StealthSequenceController {
  final Duration timeout;
  final List<String> _tokens = [];
  Timer? _resetTimer;

  StealthSequenceController({this.timeout = const Duration(seconds: 12)});

  List<String> get tokens => List.unmodifiable(_tokens);

  void addToken(String token) {
    _resetTimer?.cancel();
    _tokens.add(token);
    if (_tokens.length > 16) {
      _tokens.removeAt(0);
    }
    _resetTimer = Timer(timeout, clear);
  }

  String get encoded => _tokens.join('|');

  void clear() {
    _resetTimer?.cancel();
    _tokens.clear();
  }

  void dispose() {
    _resetTimer?.cancel();
  }
}
