import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../glass.dart';

/// The message field under a coding agent on a phone's browser.
///
/// There the agent runs in an emulated computer, which redraws its whole
/// screen for every letter and takes seconds to do it. Here the phone's own
/// text field takes the message, with its keyboard, corrections and
/// dictation, and the agent gets all of it at once.
class AgentComposer extends StatefulWidget {
  const AgentComposer({
    super.key,
    required this.agent,
    required this.focusNode,
    required this.onSend,
    this.onWriting,
    this.ready,
  });

  /// "OpenCode".
  final String agent;
  final FocusNode focusNode;

  /// Types the text and presses Return; an empty text is Return alone.
  final ValueChanged<String> onSend;

  /// The field was tapped or its text changed.
  final VoidCallback? onWriting;

  /// Completes when the agent can take a message; null when it already can.
  final Future<void> Function()? ready;

  /// The keyboard's curly quotes, as code needs them.
  static String plain(String text) =>
      text.trimRight().replaceAll(RegExp('[\u201C\u201D\u201E]'), '"').replaceAll(RegExp('[\u2018\u2019\u201A]'), "'");

  @override
  State<AgentComposer> createState() => _AgentComposerState();
}

class _AgentComposerState extends State<AgentComposer> {
  final TextEditingController _text = TextEditingController();
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_focused);
  }

  void _focused() {
    if (widget.focusNode.hasFocus) widget.onWriting?.call();
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_focused);
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_waiting) return;
    unawaited(HapticFeedback.lightImpact());
    final ready = widget.ready;
    if (ready != null) {
      // Written while the machine still wakes: it goes as soon as it can.
      setState(() => _waiting = true);
      await ready();
      if (!mounted) return;
      setState(() => _waiting = false);
    }
    final message = AgentComposer.plain(_text.text);
    _text.clear();
    widget.onSend(message);
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(21);
    return Container(
      color: const Color(0xFF0B0B0C),
      padding: const EdgeInsets.fromLTRB(9, 6, 9, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(color: const Color(0xFF1C1C1E), borderRadius: radius),
        child: CustomPaint(
          foregroundPainter: GlassRimPainter(radius, strength: 0.6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  focusNode: widget.focusNode,
                  minLines: 1,
                  maxLines: 5,
                  readOnly: _waiting,
                  textCapitalization: TextCapitalization.sentences,
                  // Return sends, as the blue key of the keyboard says; a
                  // pasted text keeps its lines.
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.send,
                  onChanged: (_) => widget.onWriting?.call(),
                  onSubmitted: (_) => _send(),
                  // Without this the keyboard would go after every message.
                  onEditingComplete: () {},
                  cursorColor: const Color(0xFF0A84FF),
                  style: const TextStyle(color: Colors.white, fontSize: 17, height: 1.3),
                  decoration: InputDecoration(
                    hintText: 'Message ${widget.agent}',
                    hintStyle: const TextStyle(color: Color(0x80EBEBF5), fontSize: 17),
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(5),
                child: Semantics(
                  button: true,
                  label: 'Send',
                  excludeSemantics: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _send,
                    child: Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(color: Color(0xFF0A84FF), shape: BoxShape.circle),
                      child: _waiting
                          ? const SizedBox.square(
                              dimension: 15,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(CupertinoIcons.arrow_up, size: 18, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
