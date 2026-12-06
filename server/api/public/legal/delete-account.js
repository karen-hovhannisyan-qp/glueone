// Account deletion on the web, for people who no longer have the app (Google Play account deletion policy).
// Uses the same endpoints as the app: sign in, then DELETE /v1/me with the password.
(function () {
  var T = {
    ar: {
      title: 'حذف حسابك في Glu-One',
      intro: 'يمكنك حذف حسابك من التطبيق (الإعدادات ← الحساب ← حذف الحساب) أو من هنا. يحذف ذلك نهائيًا من خادم Glu-One:',
      item_account: 'حسابك واسمك وبريدك وإعداداتك',
      item_readings: 'قراءات السكر والوجبات والأنشطة',
      item_sensor: 'النسخة الاحتياطية لربط المستشعر',
      item_sharing: 'المشاركة مع أفراد العائلة والعيادات، ومن تتابعهم',
      kept: 'تبقى سجلات علب المستشعرات في قائمة المخزن بدون اسمك. تبقى القراءات المحفوظة على هاتفك حتى تحذف التطبيق. يتم الحذف فورًا ولا يمكن التراجع عنه.',
      subscription: 'إذا كنت مشتركًا في Glu-One Plus، ألغِ الاشتراك أولًا من حسابك في App Store أو Google Play. حذف الحساب لا يوقفه.',
      email: 'البريد الإلكتروني', password: 'كلمة المرور',
      understand: 'أفهم أن حسابي وبياناتي ستُحذف نهائيًا.',
      submit: 'احذف حسابي',
      cant_title: 'لا تستطيع تسجيل الدخول؟',
      cant_body: 'أعد تعيين كلمة المرور من التطبيق (تسجيل الدخول ← نسيت كلمة المرور؟)، أو راسلنا على [بريد الدعم] من بريد حسابك واطلب حذفه. نؤكد الطلب بالبريد ونحذف الحساب خلال 7 أيام.',
      working: 'جارٍ الحذف…', done: 'حُذف حسابك وكل بياناته من خادم Glu-One.',
      need_all: 'أدخل البريد وكلمة المرور وضع علامة التأكيد.',
      invalid_credentials: 'البريد أو كلمة المرور غير صحيحة.', rate_limited: 'محاولات كثيرة. انتظر دقيقة ثم حاول مجددًا.',
      account_disabled: 'هذا الحساب معطّل. راسلنا لحذفه.', network: 'تعذّر الوصول إلى الخادم. تحقق من اتصال الإنترنت.', generic: 'حدث خطأ. حاول مجددًا.',
    },
    ckb: {
      title: 'سڕینەوەی هەژماری Glu-One',
      intro: 'دەتوانیت لە ئەپەکەوە (ڕێکخستنەکان ← هەژمار ← سڕینەوەی هەژمار) یان لێرەوە هەژمارەکەت بسڕیتەوە. ئەمە بە یەکجاری لە ڕاژەکاری Glu-One دەسڕێتەوە:',
      item_account: 'هەژمار، ناو، ئیمەیڵ و ڕێکخستنەکانت',
      item_readings: 'خوێندنەوەکانی شەکر، ژەمەکان و چالاکییەکانت',
      item_sensor: 'پاشەکەوتی بەستنەوەی سێنسەرەکەت',
      item_sharing: 'هاوبەشکردن لەگەڵ خێزان و کلینیکەکان، و ئەو کەسانەی بەدوایاندا دەچیت',
      kept: 'تۆماری قوتووی سێنسەرەکان بەبێ ناوت لە لیستی کۆگادا دەمێننەوە. ئەو خوێندنەوانەی لە مۆبایلەکەتدا هەڵگیراون دەمێننەوە تا ئەپەکە دەسڕیتەوە. سڕینەوە یەکسەر دەبێت و ناگەڕێتەوە.',
      subscription: 'ئەگەر بەشداری Glu-One Plusیت، یەکەمجار لە هەژماری App Store یان Google Playەکەتەوە هەڵیبوەشێنەوە. سڕینەوەی هەژمار ڕایناگرێت.',
      email: 'ئیمەیڵ', password: 'وشەی نهێنی',
      understand: 'تێدەگەم کە هەژمار و زانیارییەکانم بە یەکجاری دەسڕدرێنەوە.',
      submit: 'هەژمارەکەم بسڕەوە',
      cant_title: 'ناتوانیت بچیتە ژوورەوە؟',
      cant_body: 'لە ئەپەکەوە وشەی نهێنی بگۆڕە (چوونەژوورەوە ← وشەی نهێنیت لەبیرچووە؟)، یان لە ئیمەیڵی هەژمارەکەتەوە نامە بنێرە بۆ [ئیمەیڵی پشتگیری] و داوای سڕینەوەی بکە. بە ئیمەیڵ پشتڕاستی دەکەینەوە و لە ماوەی 7 ڕۆژدا دەیسڕینەوە.',
      working: 'سڕینەوە…', done: 'هەژمارەکەت و هەموو زانیارییەکانی لە ڕاژەکاری Glu-One سڕانەوە.',
      need_all: 'ئیمەیڵ و وشەی نهێنی بنووسە و خانەی دڵنیابوونەوە نیشانە بکە.',
      invalid_credentials: 'ئیمەیڵ یان وشەی نهێنی هەڵەیە.', rate_limited: 'هەوڵی زۆر. خولەکێک چاوەڕێ بکە و دووبارە هەوڵ بدەرەوە.',
      account_disabled: 'ئەم هەژمارە ناچالاکە. نامەمان بۆ بنێرە بۆ سڕینەوەی.', network: 'ناتوانرێت بگاتە ڕاژەکار. پەیوەندیی ئینتەرنێت بپشکنە.', generic: 'هەڵەیەک ڕوویدا. دووبارە هەوڵ بدەرەوە.',
    },
    en: {
      working: 'Deleting…', done: 'Your account and all its data were deleted from the Glu-One server.',
      need_all: 'Enter your email and password, and tick the box.',
      invalid_credentials: 'Email or password is wrong.', rate_limited: 'Too many attempts. Wait a minute and try again.',
      account_disabled: 'This account is disabled. Email us to delete it.', network: 'Can’t reach the server. Check your internet connection.', generic: 'Something went wrong. Try again.',
    },
  };
  var lang = new URLSearchParams(location.search).get('lang');
  if (!T[lang]) lang = /^(ar|ckb|ku)/.test(navigator.language || '') ? (navigator.language.indexOf('ar') === 0 ? 'ar' : 'ckb') : 'en';
  var dict = T[lang];
  function tr(key) { return dict[key] || T.en[key] || ''; }
  if (lang !== 'en') {
    document.documentElement.lang = lang;
    document.documentElement.dir = 'rtl';
    document.title = dict.title;
    document.querySelectorAll('[data-t]').forEach(function (el) {
      var v = dict[el.getAttribute('data-t')];
      if (v) el.textContent = v;
    });
  }

  var form = document.getElementById('delete-form');
  var status = document.getElementById('status');
  var button = document.getElementById('submit');
  function show(msg, ok) {
    status.textContent = msg;
    status.className = ok ? 'ok' : 'err';
  }
  function call(method, path, body, token) {
    var headers = { 'Content-Type': 'application/json', Accept: 'application/json' };
    if (token) headers.Authorization = 'Bearer ' + token;
    return fetch('/v1' + path, { method: method, headers: headers, body: JSON.stringify(body) }).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (j) {
        if (!r.ok) throw new Error(j.error || 'generic');
        return j;
      });
    }, function () { throw new Error('network'); });
  }

  form.addEventListener('submit', function (e) {
    e.preventDefault();
    var email = document.getElementById('email').value.trim();
    var password = document.getElementById('password').value;
    if (!email || !password || !document.getElementById('understand').checked) return show(tr('need_all'), false);
    button.disabled = true;
    show(tr('working'), true);
    call('POST', '/auth/login', { email: email, password: password })
      .then(function (r) { return call('DELETE', '/me', { password: password }, r.token); })
      .then(function () {
        form.querySelectorAll('input, button').forEach(function (el) { el.disabled = true; });
        show(tr('done'), true);
      })
      .catch(function (err) {
        button.disabled = false;
        show(tr(err.message) || tr('generic'), false);
      });
  });
})();
