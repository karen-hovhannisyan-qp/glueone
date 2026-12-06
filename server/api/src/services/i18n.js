// Server-side texts (push notifications and emails) in the app's three languages.
const S = {
  en: {
    urgent_low_title: '{name}: urgent low',
    urgent_low_body: 'Glucose {v} mg/dL. Check on them now.',
    low_title: '{name}: low glucose',
    low_body: 'Glucose {v} mg/dL and {trend}.',
    high_title: '{name}: high glucose',
    high_body: 'Glucose {v} mg/dL.',
    no_data_title: '{name}: no new readings',
    no_data_body: 'No readings for {m} minutes. Their phone may be out of range or offline.',
    trend_falling: 'falling', trend_rising: 'rising', trend_steady: 'steady',
    reset_subject: 'Your Glu-One password reset code',
    reset_body: 'Your code is {code}. It expires in 30 minutes.\n\nIf you didn\'t ask to reset your password, you can ignore this email.',
    invite_subject: 'Your Glu-One portal account',
    invite_body: 'An account has been created for you on the Glu-One portal.\n\nSign in at {url}\nEmail: {email}\nTemporary password: {password}\n\nYou will be asked to choose a new password and set up two-step sign-in.',
  },
  ar: {
    urgent_low_title: '{name}: انخفاض حاد',
    urgent_low_body: 'السكر {v} mg/dL. اطمئن عليه الآن.',
    low_title: '{name}: سكر منخفض',
    low_body: 'السكر {v} mg/dL و{trend}.',
    high_title: '{name}: سكر مرتفع',
    high_body: 'السكر {v} mg/dL.',
    no_data_title: '{name}: لا قراءات جديدة',
    no_data_body: 'لا قراءات منذ {m} دقيقة. قد يكون هاتفه خارج النطاق أو غير متصل.',
    trend_falling: 'ينخفض', trend_rising: 'يرتفع', trend_steady: 'مستقر',
    reset_subject: 'رمز إعادة تعيين كلمة مرور Glu-One',
    reset_body: 'رمزك هو {code}. تنتهي صلاحيته بعد 30 دقيقة.\n\nإذا لم تطلب إعادة تعيين كلمة المرور، فتجاهل هذه الرسالة.',
    invite_subject: 'حسابك في بوابة Glu-One',
    invite_body: 'تم إنشاء حساب لك في بوابة Glu-One.\n\nسجّل الدخول عبر {url}\nالبريد: {email}\nكلمة المرور المؤقتة: {password}\n\nسيُطلب منك اختيار كلمة مرور جديدة وإعداد التحقق بخطوتين.',
  },
  ckb: {
    urgent_low_title: '{name}: نزمبوونەوەی مەترسیدار',
    urgent_low_body: 'شەکر {v} mg/dL. ئێستا سەری لێ بدە.',
    low_title: '{name}: شەکری نزم',
    low_body: 'شەکر {v} mg/dL و {trend}.',
    high_title: '{name}: شەکری بەرز',
    high_body: 'شەکر {v} mg/dL.',
    no_data_title: '{name}: خوێندنەوەی نوێ نییە',
    no_data_body: 'بۆ {m} خولەک هیچ خوێندنەوەیەک نییە. لەوانەیە مۆبایلەکەی لە دەرەوەی مەودا بێت یان پەیوەست نەبێت.',
    trend_falling: 'نزم دەبێتەوە', trend_rising: 'بەرز دەبێتەوە', trend_steady: 'جێگیرە',
    reset_subject: 'کۆدی گۆڕینی وشەی نهێنیی Glu-One',
    reset_body: 'کۆدەکەت {code}ە. دوای 30 خولەک بەسەردەچێت.\n\nئەگەر داوای گۆڕینی وشەی نهێنیت نەکردووە، ئەم ئیمەیڵە پشتگوێ بخە.',
    invite_subject: 'هەژمارەکەت لە پۆرتاڵی Glu-One',
    invite_body: 'هەژمارێکت بۆ دروستکرا لە پۆرتاڵی Glu-One.\n\nلێرەوە بچۆ ژوورەوە: {url}\nئیمەیڵ: {email}\nوشەی نهێنیی کاتی: {password}\n\nداوات لێدەکرێت وشەی نهێنییەکی نوێ هەڵبژێریت و چوونەژوورەوەی دوو هەنگاوی ڕێکبخەیت.',
  },
};

export function t(lang, key, args = {}) {
  const table = S[lang] || S.en;
  const s = table[key] ?? S.en[key] ?? key;
  return s.replace(/\{(\w+)\}/g, (m, k) => (args[k] !== undefined ? String(args[k]) : m));
}
