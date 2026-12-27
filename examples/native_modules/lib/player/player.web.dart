import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// The timer in HTML. It has the parameters of the widget that Fuse generates.
class Player extends StatefulWidget {
  const Player({
    super.key,
    required this.title,
    required this.duration,
    this.onEnded,
  });

  final String title;
  final int duration;
  final void Function(int seconds)? onEnded;

  @override
  State<Player> createState() => _PlayerState();
}

class _PlayerState extends State<Player> {
  final _title = web.HTMLElement.strong();
  final _progress = web.HTMLProgressElement();
  final _button = web.HTMLButtonElement();
  final _label = web.HTMLElement.small();
  Timer? _clock;
  int _elapsed = 0;

  @override
  void initState() {
    super.initState();
    _button.onclick = ((web.Event _) => _toggle()).toJS;
    _draw();
  }

  @override
  void didUpdateWidget(Player oldWidget) {
    super.didUpdateWidget(oldWidget);
    _draw();
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  void _toggle() {
    if (_clock == null) {
      if (_elapsed >= widget.duration) _elapsed = 0;
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    } else {
      _stop();
    }
    _draw();
  }

  void _stop() {
    _clock?.cancel();
    _clock = null;
  }

  void _tick() {
    _elapsed++;
    if (_elapsed >= widget.duration) {
      _stop();
      widget.onEnded?.call(_elapsed);
    }
    if (mounted) _draw();
  }

  void _draw() {
    _title.textContent = widget.title;
    _progress
      ..max = widget.duration.toDouble()
      ..value = _elapsed.clamp(0, widget.duration).toDouble();
    _button.textContent = _clock == null ? 'Play' : 'Pause';
    _label.textContent = 'HTML, $_elapsed of ${widget.duration} s';
  }

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
    tagName: 'div',
    onElementCreated: (element) {
      (element as web.HTMLElement)
        ..style.cssText =
            'height: 100%; box-sizing: border-box; padding: 16px; gap: 12px; '
            'display: flex; flex-direction: column; align-items: center; '
            'justify-content: center; font-family: system-ui; '
            'background: #e7e0ec; color: #1d1b20;'
        ..append(_title)
        ..append(_progress)
        ..append(_button)
        ..append(_label);
    },
  );
}
