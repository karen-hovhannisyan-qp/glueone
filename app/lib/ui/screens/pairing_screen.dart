import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:gluone_sdk/gluone_sdk.dart';

import '../../app.dart';
import '../../core/bsn.dart';
import '../../services/ssn_service.dart';
import '../widgets/cloud_widgets.dart';
import '../widgets/common.dart';
import 'account/sign_in_screen.dart';

/// Add a new sensor: get the code (QR, NFC or typed), run pre-checks, then follow the native pairing steps.
class PairingScreen extends StatefulWidget {
  const PairingScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PairingScreen()));

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

enum _Stage { method, confirm, progress }

class _PairingScreenState extends State<PairingScreen> {
  _Stage _stage = _Stage.method;
  String? _bsn;
  bool _typing = false;
  bool _nfcAvailable = false;
  bool _checking = false;
  String? _inputError;
  String? _precheckError;
  final _code = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Inherited widgets can't be read in initState; reset leftover pairing state after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.app.cgm.clearPairing();
    });
    GluOneSdk.instance.isNfcAvailable().then((v) {
      if (mounted) setState(() => _nfcAvailable = v);
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _accept(String raw) {
    if (!mounted) return;
    final bsn = Bsn.parse(raw);
    setState(() {
      if (bsn == null) {
        _inputError = context.s.t('code_invalid');
      } else {
        _bsn = bsn;
        _inputError = null;
        _stage = _Stage.confirm;
      }
    });
  }

  Future<void> _scanQr() async {
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const QrScanScreen()));
    if (raw != null && mounted) _accept(raw);
  }

  Future<void> _readNfc() async {
    final s = context.s;
    try {
      _accept(await GluOneSdk.instance.readNfc(prompt: s.t('nfc_prompt')));
    } on PlatformException catch (e) {
      if (e.code == 'cancelled' || !mounted) return;
      setState(() => _inputError = s.t(e.code == 'disabled' ? 'nfc_disabled' : 'nfc_failed'));
    }
  }

  /// SDK guide requires accurate phone time and Bluetooth before binding.
  Future<void> _start() async {
    final app = context.app;
    final s = context.s;
    setState(() {
      _checking = true;
      _precheckError = null;
    });
    try {
      if (!app.cgm.isDemo) {
        final perms = await app.cgm.source!.requestPermissions();
        if (!perms.bluetooth) {
          setState(() => _precheckError = s.t('pair_err_permission'));
          return;
        }
        if (!await GluOneSdk.instance.isBluetoothOn()) {
          await GluOneSdk.instance.requestEnableBluetooth();
          setState(() => _precheckError = s.t('pair_err_bluetooth_off'));
          return;
        }
        // A Glu-One account is needed: the sensor is checked against stock, verified with Yuwell within
        // 15 minutes, and its keys are backed up so it keeps working after a phone change.
        if (!app.account.signedIn) {
          setState(() => _precheckError = s.t('pair_need_account'));
          return;
        }
        try {
          await app.cloud.activate(_bsn!);
        } catch (e) {
          setState(() => _precheckError = cloudError(s, e));
          return;
        }
        if (app.settings.serverUrl.isNotEmpty) {
          try {
            final skew = await SsnService(app.settings.serverUrl).clockSkew();
            if (skew.inMinutes.abs() >= 2) {
              setState(() => _precheckError = s.t('clock_wrong', {'m': skew.inMinutes.abs()}));
              return;
            }
          } catch (_) {
            // Server unreachable: don't block pairing; SSN verification will retry later.
          }
        }
      }
      setState(() => _stage = _Stage.progress);
      await app.cgm.startPairing(_bsn!);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScope.watch(context, (context, app) {
      final s = context.s;
      final cgm = app.cgm;
      final bound = _stage == _Stage.progress && cgm.pairingStep == 'bound';
      return PopScope(
        canPop: _stage != _Stage.progress || bound || cgm.pairingError != null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            cgm.cancelPairing();
            Navigator.of(context).pop();
          }
        },
        child: Scaffold(
          appBar: AppBar(title: Text(s.t('pair_sensor'))),
          body: SafeArea(
            child: switch (_stage) {
              _Stage.method => _method(context),
              _Stage.confirm => _confirm(context),
              _Stage.progress => _progress(context),
            },
          ),
        ),
      );
    });
  }

  Widget _method(BuildContext context) {
    final s = context.s;
    final c = context.c;
    Widget option(IconData icon, String title, String body, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Panel(
            radius: 16,
            onTap: onTap,
            child: Row(children: [
              Icon(icon, color: c.brand, size: 28),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: context.text.titleMedium),
                  Text(body, style: context.text.bodySmall),
                ]),
              ),
            ]),
          ),
        );
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text(s.t('pair_how'), style: context.text.headlineSmall),
      const SizedBox(height: 6),
      Text(s.t('pair_how_body'), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
      const SizedBox(height: 20),
      option(Icons.qr_code_scanner, s.t('scan_qr'), s.t('scan_qr_body'), _scanQr),
      if (_nfcAvailable) option(Icons.nfc, s.t('use_nfc'), s.t('use_nfc_body'), _readNfc),
      option(Icons.keyboard_outlined, s.t('type_code'), s.t('type_code_body'), () => setState(() => _typing = true)),
      if (_typing) ...[
        const SizedBox(height: 8),
        TextField(
          controller: _code,
          autofocus: true,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: s.t('code_label'), hintText: 'a45221041971'),
          onSubmitted: _accept,
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: () => _accept(_code.text), child: Text(s.t('continue'))),
      ],
      if (_inputError != null) ...[
        const SizedBox(height: 12),
        Notice(text: _inputError!, tone: NoticeTone.danger),
      ],
    ]);
  }

  Widget _confirm(BuildContext context) {
    final s = context.s;
    final c = context.c;
    final steps = [s.t('pair_step_apply'), s.t('pair_step_close'), s.t('pair_step_wait')];
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text(s.t('sensor_serial', {'serial': _bsn!}), style: context.text.headlineSmall),
      const SizedBox(height: 20),
      // These are a real sequence, so they are numbered.
      for (final (i, step) in steps.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: c.brandSoft, shape: BoxShape.circle),
              child: Text('${i + 1}', style: context.text.labelMedium?.copyWith(color: c.brand)),
            ),
            const SizedBox(width: 14),
            Expanded(child: Padding(padding: const EdgeInsets.only(top: 3), child: Text(step, style: context.text.bodyMedium))),
          ]),
        ),
      if (_precheckError != null) ...[Notice(text: _precheckError!, tone: NoticeTone.danger), const SizedBox(height: 16)],
      if (!context.app.account.signedIn && !context.app.cgm.isDemo) ...[
        OutlinedButton(
          onPressed: () async {
            await SignInScreen.open(context);
            if (mounted) setState(() => _precheckError = null);
          },
          child: Text(s.t('acc_sign_in_or_create')),
        ),
        const SizedBox(height: 8),
      ],
      FilledButton(onPressed: _checking ? null : _start, child: Text(s.t('start_pairing'))),
      const SizedBox(height: 8),
      TextButton(onPressed: () => setState(() => _stage = _Stage.method), child: Text(s.t('use_other_code'))),
    ]);
  }

  static const _uiSteps = ['pair_ui_search', 'pair_ui_connect', 'pair_ui_secure', 'pair_ui_code', 'pair_ui_setup'];

  static int _stepIndex(String? native) {
    switch (native) {
      case 'scanning':
        return 0;
      case 'connecting':
        return 1;
      case 'set_date':
      case 'identity':
        return 2;
      case 'ssn':
        return 3;
      case 'parameters':
      case 'init':
        return 4;
      case 'bound':
        return 5;
      default:
        return 0;
    }
  }

  static const _knownErrors = {
    'sensor_active', 'permission', 'bluetooth_off', 'not_found', 'already_bound', 'connect_failed', 'timeout',
    'unsupported_device', 'ssn_decode',
  };

  Widget _progress(BuildContext context) {
    final s = context.s;
    final c = context.c;
    final cgm = context.app.cgm;
    final err = cgm.pairingError;
    final current = _stepIndex(cgm.pairingStep);

    if (current == 5 && err == null) {
      final warm = cgm.sensor?.warmupEnd ?? DateTime.now().add(const Duration(minutes: 45));
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.check_circle, color: c.inRange, size: 44),
          const SizedBox(height: 16),
          Text(s.t('paired_title'), style: context.text.headlineSmall),
          const SizedBox(height: 8),
          Text(s.t('paired_body', {'time': context.fmt.time(warm)}), style: context.text.bodyMedium?.copyWith(color: c.inkSoft)),
          const Spacer(),
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.t('done'))),
        ]),
      );
    }

    final errKey = err == null ? null : (_knownErrors.contains(err) ? 'pair_err_$err' : 'pair_err_generic');
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text(err == null ? s.t('pairing_now') : s.t('pairing_failed'), style: context.text.headlineSmall),
      const SizedBox(height: 20),
      for (final (i, key) in _uiSteps.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(children: [
            SizedBox(
              width: 24,
              height: 24,
              child: i < current
                  ? Icon(Icons.check, color: c.inRange)
                  : i == current && err == null
                      ? const CircularProgressIndicator(strokeWidth: 2.4)
                      : i == current
                          ? Icon(Icons.close, color: c.low)
                          : Icon(Icons.circle_outlined, color: c.line, size: 18),
            ),
            const SizedBox(width: 14),
            Text(s.t(key), style: context.text.bodyLarge?.copyWith(color: i <= current ? c.ink : c.muted)),
          ]),
        ),
      if (errKey != null) ...[
        const SizedBox(height: 8),
        Notice(text: s.t(errKey), tone: NoticeTone.danger),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () {
            cgm.clearPairing();
            setState(() => _stage = _Stage.confirm);
          },
          child: Text(s.t('try_again')),
        ),
      ] else ...[
        const SizedBox(height: 8),
        Text(s.t('pairing_keep_close'), style: context.text.bodySmall),
      ],
    ]);
  }
}

/// Camera QR scanner. Returns the raw text of the first code that looks like an AT5 code.
class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key});

  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(context.s.t('scan_qr')),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: Stack(children: [
        MobileScanner(
          controller: _controller,
          onDetect: (capture) {
            if (_done) return;
            for (final b in capture.barcodes) {
              final v = b.rawValue;
              if (v != null && Bsn.parse(v) != null) {
                _done = true;
                Navigator.of(context).pop(v);
                return;
              }
            }
          },
        ),
        Center(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 2), borderRadius: BorderRadius.circular(18)),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: 40,
          child: Text(
            context.s.t('scan_qr_hint'),
            textAlign: TextAlign.center,
            style: context.text.bodyMedium?.copyWith(color: Colors.white),
          ),
        ),
      ]),
    );
  }
}
