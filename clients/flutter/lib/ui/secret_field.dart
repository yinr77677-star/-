import 'package:material_ui/material_ui.dart';

/// A secret is unmasked only on explicit request and while this field is active.
class SecretField extends StatefulWidget {
  const SecretField({
    super.key,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.enabled = true,
    this.autofocus = false,
    this.onSubmit,
  });

  final String label;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback? onSubmit;
  final bool enabled;
  final bool autofocus;

  @override
  State<SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<SecretField> with WidgetsBindingObserver {
  final focus = FocusNode();
  bool revealed = false;

  void mask() {
    if (mounted && revealed) setState(() => revealed = false);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(SecretField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || oldWidget.controller != widget.controller) {
      revealed = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) mask();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onFocusChange: (active) {
        if (!active) mask();
      },
      child: TextField(
        controller: widget.controller,
        focusNode: focus,
        autofocus: widget.autofocus,
        enabled: widget.enabled,
        obscureText: !revealed,
        keyboardType: TextInputType.visiblePassword,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
        onChanged: widget.onChanged,
        onSubmitted: (_) {
          mask();
          widget.onSubmit?.call();
        },
        decoration: InputDecoration(
          labelText: widget.label,
          suffixIcon: IconButton(
            tooltip: '${revealed ? "隐藏" : "显示"}${widget.label}',
            onPressed: !widget.enabled
                ? null
                : () {
                    focus.requestFocus();
                    setState(() => revealed = !revealed);
                  },
            icon: Icon(
              revealed
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
            ),
          ),
        ),
      ),
    );
  }
}
