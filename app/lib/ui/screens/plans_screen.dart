import 'package:flutter/material.dart';

import '../../app.dart';
import '../../cloud/purchases.dart';
import '../widgets/cloud_widgets.dart';
import '../widgets/common.dart';
import 'account/account_screen.dart';

/// Glu-One Plus. Prices, titles and the purchase sheet come from the App Store / Google Play.
class PlansScreen extends StatefulWidget {
  const PlansScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PlansScreen()));

  @override
  State<PlansScreen> createState() => _PlansScreenState();
}

class _PlansScreenState extends State<PlansScreen> {
  Purchases get _purchases => context.app.purchases;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.app.account.signedIn) _purchases.load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final c = context.c;
      final a = app.account;
      return Scaffold(
        appBar: AppBar(title: Text(s.t('plus_title'))),
        body: !a.signedIn
            ? ListView(padding: const EdgeInsets.all(20), children: [SignInPrompt(message: s.t('plus_sign_in'))])
            : ListenableBuilder(
                listenable: _purchases,
                builder: (context, _) {
                  final p = _purchases;
                  final sub = a.subscription;
                  return ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
                    Text(s.t('plus_intro'), style: context.text.bodyLarge?.copyWith(color: c.inkSoft)),
                    const SizedBox(height: 16),
                    for (final f in ['plus_feature_followers', 'plus_feature_history', 'plus_feature_support'])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Icon(Icons.check, size: 20, color: c.inRangeText),
                          const SizedBox(width: 12),
                          Expanded(child: Text(s.t(f), style: context.text.bodyMedium)),
                        ]),
                      ),
                    const SizedBox(height: 8),
                    Text(s.t('plus_free_note'), style: context.text.bodySmall),
                    const SizedBox(height: 20),
                    if (a.isPlus) ...[
                      Notice(
                        text: sub?['expiresAt'] == null
                            ? s.t('plus_active')
                            : s.t('plus_active_until', {'d': context.fmt.day(DateTime.parse(sub!['expiresAt'] as String).toLocal())}),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(onPressed: AccountScreen.manageSubscriptions, child: Text(s.t('acc_manage_subscription'))),
                    ] else if (!p.available)
                      Notice(text: s.t('plus_unavailable'), tone: NoticeTone.warn)
                    else ...[
                      for (final product in p.products)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Panel(
                            radius: 16,
                            onTap: p.busy ? null : () => p.buy(product),
                            child: Row(children: [
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(product.title, style: context.text.titleMedium),
                                  if (product.description.isNotEmpty) Text(product.description, style: context.text.bodySmall),
                                ]),
                              ),
                              const SizedBox(width: 12),
                              Text(product.price, style: context.text.titleMedium?.copyWith(color: c.brand)),
                            ]),
                          ),
                        ),
                      if (p.busy) const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator())),
                    ],
                    if (p.error != null) ...[const SizedBox(height: 8), Notice(text: s.t('cloud_err_${p.error}') == 'cloud_err_${p.error}' ? s.t('cloud_err_generic') : s.t('cloud_err_${p.error}'), tone: NoticeTone.danger)],
                    const SizedBox(height: 8),
                    TextButton(onPressed: p.busy || !p.available ? null : p.restore, child: Text(s.t('plus_restore'))),
                    const SizedBox(height: 12),
                    // Auto-renewal disclosure required by both stores, with links to the privacy policy and terms.
                    Text(s.t('plus_terms'), style: context.text.bodySmall),
                    Wrap(spacing: 8, children: [
                      TextButton(onPressed: () => openLegal(context, 'privacy'), child: Text(s.t('acc_privacy_policy'))),
                      TextButton(onPressed: () => openLegal(context, 'terms'), child: Text(s.t('acc_terms'))),
                    ]),
                  ]);
                },
              ),
      );
    });
  }
}
