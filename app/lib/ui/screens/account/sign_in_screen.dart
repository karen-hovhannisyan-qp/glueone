import 'package:flutter/material.dart';

import '../../widgets/cloud_widgets.dart';
import '../../widgets/common.dart';

enum _Mode { signIn, signUp, forgot, reset }

/// Sign in, create an account, or reset a forgotten password with an emailed code.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, this.startWithSignUp = false});
  final bool startWithSignUp;

  static Future<bool?> open(BuildContext context, {bool signUp = false}) =>
      Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => SignInScreen(startWithSignUp: signUp)));

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  late _Mode _mode = widget.startWithSignUp ? _Mode.signUp : _Mode.signIn;
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  bool _agreePrivacy = false;
  bool _agreeHealth = false;
  bool _busy = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    for (final c in [_email, _password, _name, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() fn) async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await fn();
    } catch (e) {
      if (mounted) setState(() => _error = cloudError(context.s, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    final s = context.s;
    final account = context.app.account;
    switch (_mode) {
      case _Mode.signIn:
        await _run(() async {
          await account.signIn(email: _email.text, password: _password.text);
          if (mounted) Navigator.of(context).pop(true);
        });
      case _Mode.signUp:
        if (!_agreePrivacy || !_agreeHealth) {
          setState(() => _error = s.t('acc_consent_required'));
          return;
        }
        await _run(() async {
          await account.signUp(email: _email.text, password: _password.text, name: _name.text);
          if (mounted) Navigator.of(context).pop(true);
        });
      case _Mode.forgot:
        await _run(() async {
          await account.requestPasswordReset(_email.text);
          if (mounted) setState(() => _mode = _Mode.reset);
        });
      case _Mode.reset:
        await _run(() async {
          await account.resetPassword(email: _email.text, code: _code.text, password: _password.text);
          if (mounted) {
            setState(() {
              _mode = _Mode.signIn;
              _password.clear();
              _info = s.t('acc_reset_done');
            });
          }
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.c;
    final title = switch (_mode) {
      _Mode.signIn => s.t('acc_sign_in'),
      _Mode.signUp => s.t('acc_create'),
      _Mode.forgot || _Mode.reset => s.t('acc_reset_title'),
    };
    final button = switch (_mode) {
      _Mode.signIn => s.t('acc_sign_in'),
      _Mode.signUp => s.t('acc_create'),
      _Mode.forgot => s.t('acc_send_code'),
      _Mode.reset => s.t('acc_save_password'),
    };
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: AutofillGroup(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
          if (_mode == _Mode.signIn || _mode == _Mode.signUp) ...[
            Text(s.t('acc_why'), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
            const SizedBox(height: 20),
          ],
          if (_mode == _Mode.forgot) ...[
            Text(s.t('acc_forgot_body'), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
            const SizedBox(height: 20),
          ],
          if (_mode == _Mode.reset) ...[
            Text(s.t('acc_reset_body', {'email': _email.text.trim()}), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
            const SizedBox(height: 20),
          ],
          if (_mode == _Mode.signUp) ...[
            TextField(controller: _name, decoration: InputDecoration(labelText: s.t('acc_name')), textCapitalization: TextCapitalization.words, autofillHints: const [AutofillHints.name]),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _email,
            enabled: _mode != _Mode.reset,
            decoration: InputDecoration(labelText: s.t('acc_email')),
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            autofillHints: const [AutofillHints.email],
          ),
          if (_mode == _Mode.reset) ...[
            const SizedBox(height: 12),
            TextField(controller: _code, decoration: InputDecoration(labelText: s.t('acc_code')), keyboardType: TextInputType.number, textDirection: TextDirection.ltr, autofillHints: const [AutofillHints.oneTimeCode]),
          ],
          if (_mode != _Mode.forgot) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: InputDecoration(
                labelText: _mode == _Mode.reset ? s.t('acc_new_password') : s.t('acc_password'),
                helperText: _mode == _Mode.signIn ? null : s.t('acc_password_rule'),
              ),
              textDirection: TextDirection.ltr,
              autofillHints: [_mode == _Mode.signIn ? AutofillHints.password : AutofillHints.newPassword],
            ),
          ],
          if (_mode == _Mode.signUp) ...[
            const SizedBox(height: 16),
            CheckboxListTile(
              value: _agreePrivacy,
              onChanged: (v) => setState(() => _agreePrivacy = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(s.t('acc_consent_privacy'), style: context.text.bodyMedium),
              subtitle: Wrap(spacing: 12, children: [
                TextButton(onPressed: () => openLegal(context, 'privacy'), child: Text(s.t('acc_privacy_policy'))),
                TextButton(onPressed: () => openLegal(context, 'terms'), child: Text(s.t('acc_terms'))),
              ]),
            ),
            CheckboxListTile(
              value: _agreeHealth,
              onChanged: (v) => setState(() => _agreeHealth = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(s.t('acc_consent_health'), style: context.text.bodyMedium),
            ),
          ],
          const SizedBox(height: 16),
          if (_error != null) ...[Notice(text: _error!, tone: NoticeTone.danger), const SizedBox(height: 12)],
          if (_info != null) ...[Notice(text: _info!), const SizedBox(height: 12)],
          FilledButton(onPressed: _busy ? null : _submit, child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4)) : Text(button)),
          const SizedBox(height: 8),
          if (_mode == _Mode.signIn) ...[
            TextButton(onPressed: () => setState(() => _mode = _Mode.forgot), child: Text(s.t('acc_forgot'))),
            TextButton(onPressed: () => setState(() => _mode = _Mode.signUp), child: Text(s.t('acc_no_account'))),
          ] else if (_mode == _Mode.signUp)
            TextButton(onPressed: () => setState(() => _mode = _Mode.signIn), child: Text(s.t('acc_have_account')))
          else
            TextButton(onPressed: () => setState(() => _mode = _Mode.signIn), child: Text(s.t('acc_back_to_sign_in'))),
        ]),
      ),
    );
  }
}
