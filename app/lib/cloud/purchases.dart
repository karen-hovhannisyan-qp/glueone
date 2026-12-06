import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import 'account.dart';
import 'api.dart';

/// Glu-One Plus through Apple in-app purchase / Google Play Billing (required by both stores for digital
/// subscriptions). The server verifies each purchase with Apple or Google before unlocking anything.
///
/// One instance lives for the whole app and listens from start-up, so a purchase interrupted by a crash, a lost
/// connection or a pending payment is finished the next time the app runs.
class Purchases extends ChangeNotifier {
  Purchases(this.account);

  final Account account;
  final _iap = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _sub;

  bool available = false;
  bool busy = false;
  String? error;
  List<ProductDetails> products = [];

  /// Call once at start-up.
  void start() {
    _sub ??= _iap.purchaseStream.listen(_onPurchases, onError: (Object e) {
      error = 'store_error';
      busy = false;
      notifyListeners();
    });
  }

  /// Loads the store's products (titles and local prices) for the plans screen.
  Future<void> load() async {
    error = null;
    start();
    available = await _iap.isAvailable();
    if (!available) {
      notifyListeners();
      return;
    }
    try {
      final plans = await account.api.get('/plans');
      final ids = <String>{};
      for (final p in (plans['plans'] as List? ?? const [])) {
        final m = Map<String, dynamic>.from(p as Map);
        ids.addAll(List<String>.from((Platform.isIOS ? m['appleProductIds'] : m['googleProductIds']) as List? ?? const []));
      }
      final resp = await _iap.queryProductDetails(ids);
      products = resp.productDetails..sort((a, b) => a.rawPrice.compareTo(b.rawPrice));
    } catch (_) {
      error = 'store_error';
    }
    notifyListeners();
  }

  /// The account id travels with the purchase (appAccountToken / obfuscatedAccountId) so the server can check
  /// that the purchase belongs to this account.
  Future<void> buy(ProductDetails product) async {
    error = null;
    busy = true;
    notifyListeners();
    final ok = await _iap.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: product, applicationUserName: account.userId));
    if (!ok) {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> restore() async {
    error = null;
    busy = true;
    notifyListeners();
    await _iap.restorePurchases(applicationUserName: account.userId);
    // Restored purchases arrive on the purchase stream; stop the spinner if none do.
    Future<void>.delayed(const Duration(seconds: 8), () {
      if (busy) {
        busy = false;
        notifyListeners();
      }
    });
  }

  Future<void> _onPurchases(List<PurchaseDetails> list) async {
    for (final p in list) {
      if (p.status == PurchaseStatus.pending) continue;
      var finish = true;
      if (p.status == PurchaseStatus.purchased || p.status == PurchaseStatus.restored) {
        if (!account.signedIn) {
          // Keep it open; it is delivered again after sign-in and the next launch.
          finish = false;
        } else {
          try {
            if (Platform.isIOS) {
              await account.api.post('/purchases/apple', body: {'transactionId': p.purchaseID});
            } else {
              await account.api.post('/purchases/google', body: {'purchaseToken': p.verificationData.serverVerificationData, 'productId': p.productID});
            }
            await account.refresh();
          } on ApiException catch (e) {
            error = e.code;
            // Server unreachable or failing: leave the transaction open so the store delivers it again.
            if (e.isNetwork || e.status >= 500) finish = false;
          }
        }
      } else if (p.status == PurchaseStatus.error) {
        error = 'store_error';
      } else if (p.status == PurchaseStatus.canceled) {
        error = null;
      }
      if (finish && p.pendingCompletePurchase) await _iap.completePurchase(p);
    }
    busy = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
