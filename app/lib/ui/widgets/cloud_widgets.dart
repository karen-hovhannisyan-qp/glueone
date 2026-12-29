import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../cloud/api.dart';
import '../../l10n/strings.dart';
import '../screens/account/sign_in_screen.dart';
import 'common.dart';

/// Readable text for a failed server call.
String cloudError(S s, Object e) {
  if (e is ApiException) {
    final key = 'cloud_err_${e.code}';
    final t = s.t(key);
    if (t != key) return t;
  }
  return s.t('cloud_err_generic');
}

Future<void> openLegal(BuildContext context, String page) async {
  final base = context.app.settings.serverUrl.replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return;
  final suffix = page == 'privacy' && context.app.settings.language != 'en' ? 'legal/privacy-ar.html' : page;
  await launchUrl(Uri.parse('$base/$suffix'), mode: LaunchMode.externalApplication);
}

/// Shown where a feature needs an account (sharing, pairing). Opens sign-in.
class SignInPrompt extends StatelessWidget {
  const SignInPrompt({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(message, style: context.text.bodyMedium?.copyWith(color: context.c.inkSoft)),
        const SizedBox(height: 16),
        FilledButton(onPressed: () => SignInScreen.open(context), child: Text(s.t('acc_sign_in_or_create'))),
      ]),
    );
  }
}

/// Asks for the account password before something is deleted for good. Runs [action] with it and stays open with the
/// error if that fails. True when it succeeded.
Future<bool> confirmWithPassword(
  BuildContext context, {
  required String title,
  required List<Widget> body,
  required Future<void> Function(String password) action,
}) async =>
    await showDialog<bool>(context: context, builder: (_) => _PasswordDialog(title: title, body: body, action: action)) ?? false;

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.title, required this.body, required this.action});
  final String title;
  final List<Widget> body;
  final Future<void> Function(String password) action;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final s = context.s;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.action(_password.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = cloudError(s, e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(widget.title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            ...widget.body,
            const SizedBox(height: 12),
            TextField(controller: _password, obscureText: true, decoration: InputDecoration(labelText: s.t('acc_password')), textDirection: TextDirection.ltr),
            if (_error != null) ...[const SizedBox(height: 8), Text(_error!, style: TextStyle(color: context.c.lowText))],
          ]),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: Text(s.t('cancel'))),
          TextButton(onPressed: _busy ? null : _confirm, child: Text(s.t('acc_delete_confirm'), style: TextStyle(color: context.c.lowText))),
        ],
      ),
    );
  }
}
