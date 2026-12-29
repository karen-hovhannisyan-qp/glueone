import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app.dart';
import '../../widgets/cloud_widgets.dart';
import '../../widgets/common.dart';
import '../plans_screen.dart';
import 'export_sheet.dart';

/// The signed-in account: plan, sign out, and account deletion (required by the App Store and Google Play).
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AccountScreen()));

  static Future<void> manageSubscriptions() => launchUrl(
        Uri.parse(Platform.isIOS ? 'https://apps.apple.com/account/subscriptions' : 'https://play.google.com/store/account/subscriptions'),
        mode: LaunchMode.externalApplication,
      );

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final a = app.account;
      if (!a.signedIn) {
        return Scaffold(appBar: AppBar(title: Text(s.t('acc_title'))), body: const SizedBox.shrink());
      }
      return Scaffold(
        appBar: AppBar(title: Text(s.t('acc_title'))),
        body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          ListTile(leading: const Icon(Icons.person_outline), title: Text(a.displayName), subtitle: Text(a.email, textDirection: TextDirection.ltr)),
          ListTile(
            leading: const Icon(Icons.workspace_premium_outlined),
            title: Text(s.t('acc_plan')),
            subtitle: Text(a.planName),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => PlansScreen.open(context),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(s.t('acc_privacy_policy')),
            onTap: () => openLegal(context, 'privacy'),
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(s.t('acc_export')),
            subtitle: Text(s.t('acc_export_body')),
            onTap: () => ExportSheet.show(context),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout),
            title: Text(s.t('acc_sign_out')),
            subtitle: Text(s.t('acc_sign_out_body')),
            onTap: () async {
              await a.signOut();
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
          ListTile(
            leading: Icon(Icons.delete_outline, color: context.c.lowText),
            title: Text(s.t('acc_delete'), style: TextStyle(color: context.c.lowText)),
            onTap: () => _confirmDelete(context),
          ),
        ]),
      );
    });
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final s = context.s;
    final account = context.app.account;
    final password = TextEditingController();
    String? error;
    var busy = false;
    final deleted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        return AlertDialog(
          title: Text(s.t('acc_delete_title')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.t('acc_delete_body')),
              if (account.isPlus) ...[
                const SizedBox(height: 12),
                Text(s.t('acc_delete_subscription')),
                TextButton(onPressed: manageSubscriptions, child: Text(s.t('acc_manage_subscription'))),
              ],
              const SizedBox(height: 12),
              TextField(controller: password, obscureText: true, decoration: InputDecoration(labelText: s.t('acc_password')), textDirection: TextDirection.ltr),
              if (error != null) ...[const SizedBox(height: 8), Text(error!, style: TextStyle(color: ctx.c.lowText))],
            ]),
          ),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.of(ctx).pop(false), child: Text(s.t('cancel'))),
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      setState(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        await account.deleteAccount(password.text);
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        setState(() {
                          busy = false;
                          error = cloudError(s, e);
                        });
                      }
                    },
              child: Text(s.t('acc_delete_confirm'), style: TextStyle(color: ctx.c.lowText)),
            ),
          ],
        );
      }),
    );
    password.dispose();
    if (deleted == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('acc_deleted'))));
      Navigator.of(context).pop();
    }
  }
}
