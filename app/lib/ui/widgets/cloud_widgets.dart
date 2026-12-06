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
