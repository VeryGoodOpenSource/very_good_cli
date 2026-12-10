class DartIdentifierGenerator {
  new([this._chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ'])
    : _nextId = [0];

  final String _chars;
  final List<int> _nextId;

  String next() {
    final r = <String>['_', for (final char in _nextId) _chars[char]];
    _increment();
    return r.join();
  }

  void _increment() {
    for (var i = 0; i < _nextId.length; i++) {
      final val = ++_nextId[i];
      if (val >= _chars.length) {
        _nextId[i] = 0;
      } else {
        return;
      }
    }
    _nextId.add(0);
  }
}
