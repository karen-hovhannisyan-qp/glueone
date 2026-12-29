import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../app.dart';
import '../../cloud/api.dart';
import '../../core/glucose.dart';
import '../widgets/charts.dart';
import '../widgets/cloud_widgets.dart';
import '../widgets/common.dart';
import 'account/consent_screen.dart';
import 'followed_screen.dart';
import 'plans_screen.dart';

/// Share your glucose with family (followers) and your clinic; follow someone who shared with you.
class SharingScreen extends StatefulWidget {
  const SharingScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SharingScreen()));

  @override
  State<SharingScreen> createState() => _SharingScreenState();
}

class _SharingScreenState extends State<SharingScreen> {
  List<Map<String, dynamic>> _shares = [];
  List<Map<String, dynamic>> _following = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  GluApi get _api => context.app.account.api;

  Future<void> _load() async {
    if (!context.app.account.signedIn) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await Future.wait([_api.get('/shares'), _api.get('/following')]);
      if (!mounted) return;
      setState(() {
        _shares = List<Map<String, dynamic>>.from((r[0]['shares'] as List).map((e) => Map<String, dynamic>.from(e as Map)));
        _following = List<Map<String, dynamic>>.from((r[1]['following'] as List).map((e) => Map<String, dynamic>.from(e as Map)));
      });
    } catch (e) {
      if (mounted) setState(() => _error = cloudError(context.s, e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _invite(String kind) async {
    final s = context.s;
    try {
      final r = await _api.post('/shares', body: {'kind': kind});
      if (!mounted) return;
      await _showCode(kind, r['code'] as String);
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'follower_limit') {
        final go = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            content: Text(s.t('share_limit', {'n': context.app.account.maxFollowers})),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.t('cancel'))),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.t('plus_title'))),
            ],
          ),
        );
        if (go == true && mounted) await PlansScreen.open(context);
      } else {
        setState(() => _error = cloudError(s, e));
      }
    }
  }

  Future<void> _showCode(String kind, String code) async {
    final s = context.s;
    final pretty = '${code.substring(0, 4)}-${code.substring(4)}';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(kind == 'clinic' ? s.t('share_clinic_title') : s.t('share_invite_title'), style: ctx.text.titleLarge),
          const SizedBox(height: 8),
          Text(kind == 'clinic' ? s.t('share_clinic_body') : s.t('share_invite_body'), style: ctx.text.bodyMedium?.copyWith(color: ctx.c.inkSoft)),
          const SizedBox(height: 20),
          Center(
            child: SelectableText(pretty, textDirection: TextDirection.ltr, style: ctx.text.displayMedium?.copyWith(color: ctx.c.brand, letterSpacing: 4)),
          ),
          const SizedBox(height: 8),
          Center(child: Text(s.t('share_code_valid'), style: ctx.text.bodySmall)),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => Clipboard.setData(ClipboardData(text: code)),
                icon: const Icon(Icons.copy, size: 20),
                label: Text(s.t('share_copy')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: () => SharePlus.instance.share(ShareParams(text: s.t(kind == 'clinic' ? 'share_clinic_message' : 'share_invite_message', {'code': pretty}))),
                icon: const Icon(Icons.ios_share, size: 20),
                label: Text(s.t('share_send')),
              ),
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _revoke(Map<String, dynamic> share) async {
    final s = context.s;
    final who = (share['followerName'] as String?)?.isNotEmpty == true
        ? share['followerName'] as String
        : (share['clinicName'] as String?) ?? (share['followerEmail'] as String?) ?? '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(share['status'] == 'pending' ? s.t('share_cancel_code_q') : s.t('share_stop_q', {'name': who})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.t('cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.t('share_stop'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.delete('/shares/${share['id']}');
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = cloudError(s, e));
    }
  }

  Future<void> _follow() async {
    final s = context.s;
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('share_follow')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.t('share_follow_body')),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: s.t('share_code')),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.t('cancel'))),
          TextButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text(s.t('share_follow_action'))),
        ],
      ),
    );
    controller.dispose();
    if (code == null || code.trim().isEmpty) return;
    try {
      final r = await _api.post('/shares/accept', body: {'code': code});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.t('share_follow_done', {'name': (r['name'] as String?) ?? ''}))));
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = cloudError(s, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final c = context.c;
      final followers = _shares.where((x) => x['kind'] == 'follower').toList();
      final clinics = _shares.where((x) => x['kind'] == 'clinic').toList();

      Widget body;
      if (!app.account.signedIn) {
        body = ListView(padding: const EdgeInsets.all(20), children: [SignInPrompt(message: s.t('share_sign_in'))]);
      } else if (app.cgm.isDemo) {
        body = ListView(padding: const EdgeInsets.all(20), children: [Notice(text: s.t('share_demo'))]);
      } else {
        body = RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 0), child: Notice(text: _error!, tone: NoticeTone.danger)),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            if (app.account.healthConsentWithdrawn)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Notice(text: s.t('share_paused'), tone: NoticeTone.warn, action: s.t('details'), onAction: () => ConsentScreen.open(context)),
              ),
            Section(
              title: s.t('share_followers'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(s.t('share_followers_body'), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
                const SizedBox(height: 8),
                for (final f in followers) _ShareTile(share: f, onRevoke: () => _revoke(f)),
                const SizedBox(height: 8),
                OutlinedButton.icon(onPressed: () => _invite('follower'), icon: const Icon(Icons.person_add_alt), label: Text(s.t('share_invite'))),
              ]),
            ),
            Section(
              title: s.t('share_clinics'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final f in clinics) _ShareTile(share: f, onRevoke: () => _revoke(f)),
                if (clinics.isEmpty) Text(s.t('share_clinics_none'), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
                const SizedBox(height: 8),
                OutlinedButton.icon(onPressed: () => _invite('clinic'), icon: const Icon(Icons.local_hospital_outlined), label: Text(s.t('share_clinic_invite'))),
              ]),
            ),
            Section(
              title: s.t('share_following'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final p in _following) FollowingTile(person: p, onChanged: _load),
                if (_following.isEmpty) Text(s.t('share_following_none'), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
                const SizedBox(height: 8),
                OutlinedButton.icon(onPressed: _follow, icon: const Icon(Icons.qr_code_2), label: Text(s.t('share_follow'))),
              ]),
            ),
          ]),
        );
      }
      return Scaffold(appBar: AppBar(title: Text(s.t('share_title'))), body: body);
    });
  }
}

class _ShareTile extends StatelessWidget {
  const _ShareTile({required this.share, required this.onRevoke});
  final Map<String, dynamic> share;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final pending = share['status'] == 'pending';
    final title = pending
        ? s.t('share_pending_code', {'code': share['code'] ?? ''})
        : (share['kind'] == 'clinic'
            ? (share['clinicName'] as String? ?? '')
            : ((share['followerName'] as String?)?.isNotEmpty == true ? share['followerName'] as String : share['followerEmail'] as String? ?? ''));
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(share['kind'] == 'clinic' ? Icons.local_hospital_outlined : Icons.person_outline),
      title: Text(title),
      subtitle: Text(pending ? s.t('share_pending') : s.t('share_active_since', {'d': context.fmt.day(DateTime.parse(share['acceptedAt'] as String).toLocal())})),
      trailing: TextButton(onPressed: onRevoke, child: Text(pending ? s.t('cancel') : s.t('share_stop'))),
    );
  }
}

/// A person you follow, with their latest glucose. Also shown on the Today screen.
class FollowingTile extends StatelessWidget {
  const FollowingTile({required this.person, required this.onChanged});
  final Map<String, dynamic> person;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final latest = person['latest'] == null ? null : Map<String, dynamic>.from(person['latest'] as Map);
    final v = latest?['mgdl'] as int?;
    final t = latest == null ? null : DateTime.fromMillisecondsSinceEpoch(latest['t'] as int);
    final range = v == null ? null : context.targets.classify(v);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.favorite_outline),
      title: Text((person['name'] as String?) ?? ''),
      subtitle: Text(person['paused'] == true ? s.t('follow_paused') : t == null ? s.t('follow_no_data') : agoText(context, t)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (v != null)
          Text(context.units.value(v),
              style: context.text.titleLarge?.copyWith(color: rangeColor(context.c, range!, asText: true)), textDirection: TextDirection.ltr),
        if (latest != null) ...[const SizedBox(width: 6), TrendArrow(trend: latest['trend'] as int? ?? 0, size: 18, color: context.c.inkSoft)],
        const Icon(Icons.chevron_right),
      ]),
      onTap: () async {
        await FollowedScreen.open(context, person);
        await onChanged();
      },
    );
  }
}
