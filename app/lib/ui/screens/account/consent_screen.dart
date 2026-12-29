import 'package:flutter/material.dart';

import '../../../app.dart';
import '../../widgets/cloud_widgets.dart';
import '../../widgets/common.dart';

/// Consent to storing health data on the server (GDPR Art. 7(3)): withdraw it, give it again, and delete what is
/// already stored. The app itself and the account keep working without it.
class ConsentScreen extends StatefulWidget {
  const ConsentScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ConsentScreen()));

  @override
  State<ConsentScreen> createState() => _ConsentScreenState();
}

class _ConsentScreenState extends State<ConsentScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action, String done) async {
    final s = context.s;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    String message;
    try {
      await action();
      message = s.t(done);
    } catch (e) {
      message = cloudError(s, e);
    }
    // Not in the page: the buttons are at its end, so a message at the top could stay unseen.
    messenger.showSnackBar(SnackBar(content: Text(message)));
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _withdraw() async {
    final s = context.s;
    final account = context.app.account;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('consent_withdraw_q')),
        content: Text('${s.t('consent_warning')}\n\n${s.t('consent_withdraw_again')}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.t('cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.t('consent_withdraw'))),
        ],
      ),
    );
    if (ok == true && mounted) await _run(account.withdrawHealthConsent, 'consent_withdrawn_done');
  }

  Future<void> _delete() async {
    final s = context.s;
    final deleted = await confirmWithPassword(
      context,
      title: s.t('consent_delete_title'),
      body: [Text(s.t('consent_delete_body'))],
      action: context.app.account.deleteHealthData,
    );
    if (deleted && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('consent_deleted'))));
  }

  List<Widget> _given(BuildContext context) {
    final s = context.s;
    return [
      Section(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.t('consent_on_body'), style: context.text.bodyMedium),
          TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => openLegal(context, 'privacy'),
            child: Text(s.t('acc_privacy_policy')),
          ),
        ]),
      ),
      Section(
        title: s.t('consent_if_title'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (key, icon) in const [
            ('consent_if_store', Icons.cloud_off_outlined),
            ('consent_if_share', Icons.visibility_off_outlined),
            ('consent_if_phone', Icons.phone_android_outlined),
            ('consent_if_old', Icons.storage_outlined),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icon, size: 20, color: context.c.inkSoft),
                const SizedBox(width: 12),
                Expanded(child: Text(s.t(key), style: context.text.bodyMedium)),
              ]),
            ),
          const SizedBox(height: 4),
          Notice(text: s.t('consent_warning'), tone: NoticeTone.warn, icon: Icons.warning_amber_outlined),
          const SizedBox(height: 20),
          OutlinedButton(onPressed: _busy ? null : _withdraw, child: Text(s.t('consent_withdraw'))),
        ]),
      ),
    ];
  }

  List<Widget> _withdrawn(BuildContext context, DateTime? at) {
    final s = context.s;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Notice(text: s.t('consent_off_body', {'d': at == null ? '—' : '${context.fmt.day(at)} ${at.year}'}), tone: NoticeTone.warn),
      ),
      Section(
        title: s.t('consent_give_title'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // The same words as at sign-up.
          Text(s.t('acc_consent_health'), style: context.text.bodyMedium),
          const SizedBox(height: 8),
          Text(s.t('consent_give_note'), style: context.text.bodyMedium?.copyWith(color: context.c.inkSoft)),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => openLegal(context, 'privacy'),
              child: Text(s.t('acc_privacy_policy')),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : () => _run(context.app.account.giveHealthConsent, 'consent_given_done'),
            child: Text(s.t('consent_give')),
          ),
        ]),
      ),
      const Divider(),
      ListTile(
        enabled: !_busy,
        leading: Icon(Icons.delete_outline, color: context.c.lowText),
        title: Text(s.t('consent_delete'), style: TextStyle(color: context.c.lowText)),
        subtitle: Text(s.t('consent_delete_sub')),
        onTap: _delete,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final a = app.account;
      return Scaffold(
        appBar: AppBar(title: Text(context.s.t('consent_title'))),
        body: !a.signedIn
            ? const SizedBox.shrink()
            : ListView(padding: const EdgeInsets.only(bottom: 32), children: [
                if (_busy) const LinearProgressIndicator(minHeight: 2),
                ...a.healthConsentWithdrawn ? _withdrawn(context, a.healthConsentWithdrawnAt) : _given(context),
              ]),
      );
    });
  }
}
