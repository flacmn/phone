part of '../screens.dart';

Future<String?> _askName(BuildContext context, String title, {String initial = '', bool digits = false}) => _ask(
  context,
  title,
  initial: initial,
  placeholder: digits ? 'Code' : 'Name',
  keyboard: digits ? TextInputType.number : null,
  action: digits ? 'Connect' : 'Save',
);

/// An alert with a text field: what's typed, or null on Cancel. flacmn's own alert on both platforms ([_alert]).
Future<String?> _ask(
  BuildContext context,
  String title, {
  String? message,
  String initial = '',
  String placeholder = '',
  TextInputType? keyboard,
  String action = 'Save',
  bool words = true,
}) => _alert<String>(
  context,
  title: title,
  message: message,
  field: (d) => _OwnsText(
    initial: initial,
    builder: (text) => _AlertField(text: text, placeholder: placeholder, keyboard: keyboard, words: words, done: d),
  ),
  actions: [('Cancel', null, false), (action, _AlertField.typed, false)],
);

/// Holds [_ask]'s text field's controller for as long as the dialog is up: disposed with the dialog's route, after
/// its closing animation, so it's never used once disposed.
class _OwnsText extends StatefulWidget {
  const _OwnsText({required this.initial, required this.builder});
  final String initial;
  final Widget Function(TextEditingController text) builder;

  @override
  State<_OwnsText> createState() => _OwnsTextState();
}

class _OwnsTextState extends State<_OwnsText> {
  late final text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(text);
}

/// An alert asking before [action]: true when it's chosen. [destructive] shows the action in red.
Future<bool> _confirm(
  BuildContext context,
  String title,
  String message,
  String action, {
  bool destructive = false,
}) async =>
    await _alert<bool>(
      context,
      title: title,
      message: message,
      actions: [('Cancel', false, false), (action, true, destructive)],
    ) ??
    false;

/// An alert that only tells: OK closes it.
Future<void> _tell(BuildContext context, String title, String message) =>
    _alert<void>(context, title: title, message: message, actions: [('OK', null, false)]);

/// flacmn's one alert, alike on iOS and Android, in the action sheet's style: raised
/// paper with 2 pt corners, the title and message, then each action a full-width row under a hairline, the last one
/// the action (red when it deletes). [field] puts a text field under the message; an action whose value is
/// [_AlertField.typed] answers with what's typed. It scrolls at a large text size rather than overflow.
Future<T?> _alert<T>(
  BuildContext context, {
  required String title,
  String? message,
  Widget Function(void Function(String) done)? field,
  required List<(String, Object?, bool)> actions,
}) => showDialog<T>(
  context: context,
  builder: (d) {
    String typed = '';
    void done(String v) => Navigator.pop(d, v as T);
    return Dialog(
      backgroundColor: raised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: cornered,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ink),
                      ),
                    ),
                    if (message != null) ...[
                      const SizedBox(height: 6),
                      Text(message, style: const TextStyle(fontSize: 15, color: ink2, height: 1.35)),
                    ],
                    if (field != null) ...[
                      const SizedBox(height: 12),
                      NotificationListener<_Typed>(
                        onNotification: (n) {
                          typed = n.text;
                          return true;
                        },
                        child: field(done),
                      ),
                    ],
                  ],
                ),
              ),
              for (final (i, (label, value, destructive)) in actions.indexed)
                InkWell(
                  onTap: () => Navigator.pop(d, (identical(value, _AlertField.typed) ? typed : value) as T?),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 50),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: line)),
                    ),
                    child: Semantics(
                      button: true,
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 17,
                          color: destructive ? red : ink,
                          fontWeight: i == actions.length - 1 && actions.length > 1 ? FontWeight.w700 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  },
);

/// What's typed in an alert's field, passed up to [_alert] as it changes.
class _Typed extends Notification {
  _Typed(this.text);
  final String text;
}

/// An alert's text field, in flacmn's style on both platforms: a charcoal underline, the keyboard's return answers.
class _AlertField extends StatelessWidget {
  const _AlertField({
    required this.text,
    required this.placeholder,
    required this.keyboard,
    required this.words,
    required this.done,
  });
  final TextEditingController text;
  final String placeholder;
  final TextInputType? keyboard;
  final bool words;
  final void Function(String) done;

  /// An action's value meaning "what's typed".
  static const typed = Object();

  @override
  Widget build(BuildContext context) {
    _Typed(text.text).dispatch(context);
    return TextField(
      controller: text,
      autofocus: true,
      keyboardType: keyboard,
      autocorrect: words,
      textCapitalization: words ? TextCapitalization.sentences : TextCapitalization.none,
      cursorColor: ink,
      style: const TextStyle(fontSize: 17, color: ink),
      decoration: InputDecoration(
        hintText: placeholder,
        isDense: true,
        enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: line)),
        focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: ink, width: 2)),
      ),
      onChanged: (v) => _Typed(v).dispatch(context),
      onSubmitted: done,
    );
  }
}
