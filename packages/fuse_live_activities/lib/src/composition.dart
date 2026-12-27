part of '../fuse_live_activities.dart';

/// A native timer operation. Its id identifies the latest accepted action.
final class LiveAction {
  const LiveAction.extend(this.id, this.label, this.duration) : _skip = false;
  const LiveAction.skip(this.id, this.label)
    : duration = Duration.zero,
      _skip = true;
  final bool _skip;
  final String id;
  final String label;
  final Duration duration;

  Map<String, Object> _encode() {
    _checkId(id);
    if (label.trim().isEmpty ||
        duration.isNegative ||
        (!_skip && duration.inMilliseconds == 0) ||
        duration > const Duration(days: 1)) {
      throw ArgumentError(
        'Supply a label and a timer change of at most one day.',
      );
    }
    return {'id': id, 'label': label, 'delta': duration.inMilliseconds};
  }
}

/// Semantic native content. Standard Android notifications flatten the layout.
final class LiveBlock {
  const LiveBlock._(
    this._type, {
    String? text,
    String? value,
    double? progress,
    List<LiveBlock>? children,
  }) : _text = text,
       _value = value,
       _progress = progress,
       _children = children;
  const LiveBlock.row(List<LiveBlock> items) : this._('row', children: items);
  const LiveBlock.column(List<LiveBlock> items)
    : this._('column', children: items);
  const LiveBlock.text(String text) : this._('text', text: text);
  const LiveBlock.subtitle(String text) : this._('subtitle', text: text);
  const LiveBlock.metric(String label, String value)
    : this._('metric', text: label, value: value);
  const LiveBlock.icon(String symbol, {required String fallback})
    : this._('icon', text: symbol, value: fallback);
  const LiveBlock.progress(double fraction)
    : this._('progress', progress: fraction);
  const LiveBlock.countdown() : this._('countdown');

  final String _type;
  final String? _text;
  final String? _value;
  final double? _progress;
  final List<LiveBlock>? _children;

  Map<String, Object> _encode(int depth) {
    if (depth >= 4 ||
        _text?.trim().isEmpty == true ||
        _value?.trim().isEmpty == true ||
        _children?.isEmpty == true ||
        (_progress != null &&
            (!_progress.isFinite || _progress < 0 || _progress > 1))) {
      throw ArgumentError(
        'Use nonempty text and groups up to depth 4 and progress in [0,1].',
      );
    }
    return {
      'type': _type,
      if (_text != null) 'text': _text,
      if (_value != null) 'value': _value,
      if (_progress != null) 'progress': _progress,
      if (_children != null)
        'children': [for (final child in _children) child._encode(depth + 1)],
    };
  }
}
