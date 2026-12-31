# صقر للآيفون

مدير تحميل للفيديوهات والملفات، بنفس فكرة نسختي ويندوز وأندرويد وشكلهما.

- الفيديو: [yt-dlp](https://github.com/yt-dlp/yt-dlp) يعمل داخل التطبيق على [Python للآيفون](https://github.com/beeware/Python-Apple-support)، وسكربتات المواقع تعمل على JavaScriptCore من Apple
- دمج الصوت والصورة وتحويل MP3: مكتبات FFmpeg وLAME (`App/Engine/media.c`)
- التحميل السريع: محرك خاص (`App/Core/FastDownload.swift`) يقسم الملف على عدة اتصالات ويعيد توزيع العمل بينها
- الواجهة: SwiftUI، من iOS 16 فما فوق

## البناء

يحتاج جهاز Mac فيه Xcode و[XcodeGen](https://github.com/yonaskolb/XcodeGen):

    Tools/vendor.sh     # مرة واحدة: يجلب Python ويبني FFmpeg
    xcodegen
    open Saqr.xcodeproj

وإلا فيبنيه GitHub تلقائياً مع كل تعديل (`.github/workflows/build.yml`) ويضع `Saqr.ipa` غير موقّع في صفحة Releases.

كود صقر برخصة MIT. ‏FFmpeg وLAME برخصة LGPL. نصوص الرخص في `Resources/licenses`.
حمّل فقط ما يحق لك تحميله.
