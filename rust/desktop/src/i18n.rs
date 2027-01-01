use std::sync::atomic::{AtomicBool, Ordering};
static EN: AtomicBool = AtomicBool::new(false);
pub fn set(en: bool) {
    EN.store(en, Ordering::Relaxed)
}
pub fn english() -> bool {
    EN.load(Ordering::Relaxed)
}
pub fn tr(s: &str) -> &str {
    if !english() {
        return s;
    }
    match s {
        "مجوزها" => "Permissions",
        "مجوزهای باب‌نویس را فعال کنید" => "Set up Bobnevis permissions",
        "برای دیکته، میکروفون و دسترسی‌پذیری را فعال کنید. برای ضبط جلسه، ضبط صفحه و صدای سیستم را هم فعال کنید. بعداً هم از تنظیمات می‌توانید این کار را انجام دهید." => {
            "Enable Microphone and Accessibility for dictation. To record meetings, also enable Screen & System Audio Recording. You can change these later in Settings."
        }
        "ادامه با مجوزهای فعلی" => "Continue with current permissions",
        "جست‌وجو در برگه‌ها" => "Search sheets",
        "بررسی دوباره" => "Check again",
        "مجاز" => "Allowed",
        "غیرفعال" => "Off",
        "درخواست نشده" => "Not requested",
        "محدود" => "Restricted",
        "مدیریت" => "Manage",
        "فعال‌سازی" => "Enable",
        "دسترسی‌پذیری" => "Accessibility",
        "ضبط صدای سیستم" => "System audio recording",
        "ضبط صدا و دیکته" => "Voice recording and dictation",
        "نوشتن دیکته در کادر فعال برنامه‌های دیگر" => {
            "Insert dictation into the focused field in other apps"
        }
        "ضبط صدای یک برنامه یا همهٔ برنامه‌ها" => {
            "Record audio from one app or all apps"
        }
        "ضبط صفحه و صدای سیستم را فعال کنید. اگر از قبل فعال است، مورد قبلی را حذف کنید و این نسخه را از فایندر اضافه کنید." => {
            "Enable Screen & System Audio Recording. If already enabled, remove the old entry and add this copy from Finder."
        }
        "وضعیت مجوزهای همین نسخهٔ باب‌نویس" => {
            "Access for this copy of Bobnevis"
        }
        "پس از تغییر مجوز، اگر مک درخواست کرد، برنامه را دوباره باز کنید." => {
            "If macOS asks you to restart Bobnevis, finish recording first."
        }

        "این میان‌بر در دسترس نیست. ترکیب دیگری را امتحان کنید." => {
            "Shortcut unavailable. Try another combination."
        }
        "باب‌نویس" => "Bobnevis",
        "تنظیمات…" => "Settings…",
        "پنهان کردن باب‌نویس" => "Hide Bobnevis",
        "خروج از باب‌نویس" => "Quit Bobnevis",
        "پرونده" => "File",
        "برگه جدید" => "New sheet",
        "افزودن فایل…" => "Add file…",
        "ذخیره" => "Save",
        "خروجی مارک‌داون…" => "Export Markdown…",
        "برچسب‌های برگه" => "Sheet tags",
        "ویرایش" => "Edit",
        "واگرد" => "Undo",
        "انجام دوباره" => "Redo",
        "برش" => "Cut",
        "کپی" => "Copy",
        "چسباندن" => "Paste",
        "انتخاب همه" => "Select all",
        "صدا" => "Audio",
        "انتخاب منبع…" => "Select source…",
        "شروع یا توقف ضبط" => "Start or stop recording",
        "پخش یا مکث" => "Play or pause",
        "پنجره" => "Window",
        "کوچک کردن" => "Minimize",
        "بزرگ‌نمایی" => "Zoom",
        "تمام صفحه" => "Full screen",
        "بستن پنجره" => "Close window",
        "صدای سیستم" => "System audio",
        "پیش از بستن برنامه، کار جاری را تمام کنید." => {
            "Finish the current task before closing."
        }
        "ذخیره شد" => "Saved",
        "ویرایشگر در دسترس نیست" => "Editor unavailable",
        "جست‌وجو یا افزودن برچسب…" => "Find or add tags…",
        "نام یا جست‌وجوی مخاطب…" => "Name or find a contact…",
        "نام…" => "Name…",
        "متن زنده خاموش است." => "Live transcription is off.",
        "نمایش متن زنده" => "Show live transcript",
        "پیش‌نمایش در دسترس نیست. پس از پایان ضبط، متن کامل نوشته می‌شود." => {
            "Live preview is unavailable. The full transcript will be ready after you stop."
        }
        "متن کپی شد" => "Text copied",
        "پیش از خروج کامل، ضبط یا پردازش را به پایان برسانید." => {
            "Finish recording or processing before quitting."
        }
        "در حال شناسایی گویندگان…" => "Identifying speakers…",
        "انتخاب منبع" => "Select source",
        "میکروفون" => "Microphone",
        "افزودن فایل" => "Add file",
        "پس از پایان کار جاری، فایل را دوباره رها کنید." => {
            "Drop the file again after this task finishes."
        }
        "فایل صوتی یا ویدیویی را رها کنید." => {
            "Drop audio or video here."
        }
        "ضبط در نسخهٔ آزمایشی غیرفعال است." => {
            "Recording is disabled in preview."
        }
        "در حال ذخیرهٔ صدا…" => "Saving audio…",
        "در حال شروع ضبط…" => "Starting recording…",
        "صدا در نسخهٔ آزمایشی غیرفعال است." => {
            "Audio is disabled in preview."
        }
        "همهٔ برگه‌ها" => "All sheets",
        "برچسب‌ها" => "Tags",
        "افراد" => "People",
        "تاریخچهٔ دیکته" => "Dictation history",
        "هنوز دیکته‌ای ذخیره نشده است." => "No saved dictations yet.",
        "کپی شد" => "Copied",
        "تأیید حذف" => "Confirm deletion",
        "حذف" => "Delete",
        "انصراف" => "Cancel",
        "جدیدتر" => "Newer",
        "قدیمی‌تر" => "Older",
        "بازیابی ضبط‌ها" => "Recover recordings",
        "ضبط‌های ناتمام اینجا می‌مانند تا متنشان ذخیره شود." => {
            "These recordings stay here until their transcripts are saved."
        }
        "پخش" => "Play",
        "مکث" => "Pause",
        "رونویسی ناتمام" => "Unfinished transcript",
        "نیاز به تلاش دوباره" => "Retry needed",
        "مقصد" => "Destination",
        "پس از رونویسی ذخیره شود در" => "Save transcript to",
        "در صف" => "Queued",
        "صدای پخش ممکن است در ضبط فعلی شنیده شود." => {
            "Playback may be picked up by the current recording."
        }
        "تلاش دوباره" => "Retry",
        "همهٔ افراد" => "All people",
        "زمان گفتار" => "Speaking time",
        "سهم گفتار" => "Speaking share",
        "تعداد واژه‌ها" => "Words spoken",
        "واژه در دقیقه" => "Words per minute",
        "برگه‌ها" => "Sheets",
        "واژه‌های پرتکرار" => "Frequent words",
        "آخرین حضور" => "Last heard",
        "گفت‌وگوها" => "Conversations",
        "یادداشت" => "Note",
        "هنوز گفت‌وگویی برای این فرد ثبت نشده است." => {
            "No conversations with this person yet."
        }
        "همهٔ برچسب‌ها  →" => "← All tags",
        "روی نام گوینده در برگه بزنید و او را به مخاطبان اضافه کنید." => {
            "Click a speaker name on a sheet to add someone."
        }
        "برای افزودن برچسب، دکمهٔ کنار عنوان برگه را بزنید." => {
            "Use the tag button beside the title to add tags."
        }
        "کپی متن" => "Copy text",
        "کپی با زمان و گوینده" => "Copy with times and speakers",
        "زیرنویس این بخش…" => "Section subtitles…",
        "بازگردانی متن اصلی" => "Restore original",
        "رونویسی دوباره" => "Transcribe again",
        "نمایش فایل" => "Show file",
        "برداشتن سنجاق" => "Unpin",
        "سنجاق صدا" => "Pin audio",
        "حذف صدا و حفظ متن" => "Remove audio and keep text",
        "حذف بخش و انتقال صدا به سطل زباله" => {
            "Delete section and move audio to Trash"
        }
        "حذف بخش" => "Delete section",
        "نام تازه‌ای برای فایل انتخاب کنید" => {
            "Choose a new file name."
        }
        "فایل ذخیره شد." => "File saved.",
        "نام برچسب را بنویسید." => "Enter a tag.",
        "یک برگه را انتخاب کنید" => "Select a sheet",
        "گویندگان" => "Speakers",
        "شناسایی…" => "Identifying…",
        "برچسب" => "Tags",
        "＋ افراد" => "＋ People",
        "افزودن" => "Add",
        "بله" => "Yes",
        "خیر" => "No",
        "فقط در این برگه" => "This sheet only",
        "نمایهٔ مخاطب" => "View contact",
        "برداشتن نام" => "Unlink name",
        "شناسه کپی شد" => "ID copied",
        "تغییر نام" => "Rename",
        "تأیید حذف مخاطب" => "Confirm removal",
        "حذف مخاطب" => "Remove contact",
        "فقط مخاطب حذف می‌شود. برگه‌ها و صداها باقی می‌مانند." => {
            "Only this contact will be removed. Sheets and audio stay intact."
        }
        "صدا هنوز آموخته نشده است" => "No voice samples learned yet",
        "همراه با" => "Together with",
        "شناسایی گویندگان انجام نشد. دریافت مدل را بررسی کنید." => {
            "Speaker identification failed. Check the speaker model."
        }
        "صدایی دریافت نشد. پخش صدا در برنامهٔ انتخابی را بررسی کنید." => {
            "No audio received. Check that the selected app is playing."
        }
        "صدایی دریافت نشد. منبع صدا را بررسی کنید." => {
            "No audio received. Check your source."
        }
        "تنظیمات" => "Settings",
        "بعد از پایان کار جاری دوباره تلاش کنید." => {
            "Try again when the current task finishes."
        }
        "تغییر ورود خودکار انجام نشد." => "Could not update login settings.",
        "روشن" => "On",
        "خاموش" => "Off",
        "خروجی مارک‌داون" => "Export Markdown",
        "شروع و توقف ضبط" => "Start and stop recording",
        "پخش و مکث" => "Play and pause",
        "بازگشت" => "Back",
        "زبان برنامه" => "Interface language",
        "فارسی" => "Persian",
        "اجرا هنگام ورود" => "Open at login",
        "ظاهر برنامه" => "Appearance",
        "سیستم" => "System",
        "تیره" => "Dark",
        "منبع ضبط" => "Recording source",
        "فضای ضبط‌ها" => "Audio storage",
        "نامحدود" => "Unlimited",
        "۱ گیگ" => "1 GB",
        "۵ گیگ" => "5 GB",
        "۱۰ گیگ" => "10 GB",
        "زبان گفتار" => "Speech language",
        "زبان ضبط‌ها و فایل‌ها" => "Recording and file language",
        "خودکار" => "Auto",
        "انگلیسی" => "English",
        "متن زنده هنگام ضبط" => "Live text while recording",
        "برای کاهش مصرف باتری خاموش کنید. پس از توقف ضبط، متن کامل نوشته می‌شود." => {
            "Turn off to save battery. The full transcript is generated when you stop recording."
        }
        "توقف خودکار ضبط" => "Recording limit",
        "۱ ساعت" => "1 hour",
        "۲ ساعت" => "2 hours",
        "۴ ساعت" => "4 hours",
        "دیدن راهنما" => "Replay tour",
        "آشنایی با باب‌نویس" => "Meet Bobnevis",
        "نیم‌فاصله" => "Persian half-spaces",
        "عددهای فارسی" => "Persian digits",
        "ذخیرهٔ خودکار زیرنویس کنار ویدیو" => "Save SRT beside videos",
        "قلم" => "Typeface",
        "وزیرمتن" => "Vazirmatn",
        "استعداد" => "Estedad",
        "شبنم" => "Shabnam",
        "ضخامت" => "Weight",
        "نازک" => "Thin",
        "خیلی سبک" => "Extra Light",
        "سبک" => "Light",
        "معمولی" => "Regular",
        "اندازه" => "Size",
        "پوشهٔ ضبط‌ها" => "Recordings folder",
        "تأیید انتقال همهٔ ضبط‌ها به سطل زباله" => {
            "Confirm moving recordings to Trash"
        }
        "پاک کردن صدای ضبط‌ها" => "Clear recorded audio",
        "ابتدا کار جاری را تمام کنید" => "Finish the current task first",
        "لغو" => "Cancel",
        "میان‌برهای صفحه‌کلید" => "Keyboard shortcuts",
        "در پیش‌نمایش، میکروفون و میان‌بر سراسری خاموش‌اند." => {
            "Microphone and global shortcuts are disabled in preview."
        }
        "برای دیکته از دکمهٔ نوار کناری استفاده کنید." => {
            "Use Dictate in the sidebar."
        }
        "میان‌بر در دسترس نیست. از دکمهٔ دیکته استفاده کنید." => {
            "Shortcut unavailable. Use Dictate."
        }
        "یک ضربه برای شروع و یکی برای پایان. برای پایان با رها کردن میان‌بر، دست‌کم یک ثانیه ضبط کنید." => {
            "Tap to start and tap again to finish. Hold for at least one second of recording and release to finish."
        }
        "برای صحبت کلیدها را نگه دارید و برای پایان رها کنید." => {
            "Hold the shortcut to talk and release to finish."
        }
        "یک بار برای شروع و بار دیگر برای پایان فشار دهید." => {
            "Tap once to start and again to finish."
        }
        "پس از پایان، متن جایگزین محتوای کلیپ‌بورد می‌شود." => {
            "Finished text replaces your clipboard."
        }
        "متن را در نوار دیکته ببینید و در صورت نیاز کپی کنید." => {
            "Review text before copying."
        }
        "متن یک‌جا در کادر انتخاب‌شده هنگام پایان دیکته نوشته می‌شود. اگر نشد، کپی می‌شود." => {
            "Text goes to the active field when you finish. If insertion fails, the text is copied."
        }
        "دکمهٔ دیکته متن را به برگه اضافه می‌کند. در برنامه‌های دیگر از کپی استفاده کنید." => {
            "Dictate adds text to the sheet. Use Copy for other apps."
        }
        "شیوهٔ دیکته" => "Shortcut mode",
        "ضربه و نگه‌داشتن" => "Tap and hold",
        "فقط نگه‌داشتن" => "Hold",
        "یک فشار" => "Tap",
        "بدون میان‌بر" => "Disabled",
        "پس از پایان ضبط دوباره تلاش کنید." => {
            "Try again after recording."
        }
        "بازگشت به میان‌بر پیش‌فرض" => "Reset shortcut",
        "پس از دیکته" => "After dictation",
        "درج متن" => "Insert",
        "کپی خودکار" => "Copy",
        "توقف بعد از سکوت" => "Stop after silence",
        "هرگز" => "Never",
        "۲ ثانیه" => "2 sec",
        "۳ ثانیه" => "3 sec",
        "۵ ثانیه" => "5 sec",
        "صدای شروع و پایان" => "Start and stop sounds",
        "نگهداری تاریخچهٔ دیکته" => "Keep dictation history",
        "فقط متن دیکته روی این دستگاه ذخیره می‌شود. خاموش کردن، تاریخچهٔ قبلی را پاک نمی‌کند." => {
            "Dictation text stays on this device. Turning this off keeps past entries."
        }
        "صدا روی دستگاه پردازش می‌شود و ذخیره نمی‌شود. هر دیکته تا پنج دقیقه ادامه دارد." => {
            "Audio is processed locally and discarded. Dictations last up to five minutes."
        }
        "دسترسی لازم برای درج در برنامه‌های دیگر فعال است." => {
            "Accessibility is enabled for inserting text in other apps."
        }
        "برای درج در برنامه‌های دیگر، دسترسی Accessibility لازم است. در غیر این صورت متن کپی می‌شود." => {
            "Allow Accessibility for typing into other apps. Otherwise results go to the clipboard."
        }
        "باز کردن تنظیمات دسترسی" => "Open Accessibility settings",
        "کپی آخرین دیکته" => "Copy last dictation",
        "پیش‌نمایش نوار دیکته" => "Preview dictation panel",
        "تبدیل گفتار فارسی و انگلیسی به متن روی دستگاه شما" => {
            "Offline Persian and English transcription"
        }
        "نسخه‌ها در گیت‌هاب" => "Releases on GitHub",
        "پوشهٔ داده‌ها" => "Open data folder",
        "پیش از به‌روزرسانی یا کپی پوشهٔ داده‌ها، باب‌نویس را کامل ببندید." => {
            "Quit Bobnevis before updating or copying the data folder."
        }
        "کپی فرمان برای ابزارهای هوش مصنوعی" => {
            "Copy CLI command for AI tools"
        }
        "مسیر فایل را به پایان فرمان اضافه کنید." => {
            "Append a file path to the command."
        }
        "از ترکیب یک حرف یا عدد با کلید کنترل، آلت یا فرمان استفاده کنید." => {
            "Use a letter or digit with Control, Option or Command."
        }
        "عمومی" => "General",
        "دیکته" => "Dictation",
        "درباره" => "About",
        "دکمهٔ دیکته" => "Dictate",
        "در تنظیمات دیکته می‌توانید میان‌بر و روش دریافت متن را تغییر دهید. تاریخچهٔ دیکته‌ها در نوار کناری است." => {
            "Choose a shortcut and destination in Dictation settings. Find past dictations in the sidebar."
        }
        "با افزودن فایل یا کشیدن آن روی برگه، تبدیل صدا به متن شروع می‌شود." => {
            "Drop a recording onto a sheet to transcribe it."
        }
        "با دکمهٔ پخش کنار هر بخش به صدای آن گوش دهید و از برگه خروجی بگیرید." => {
            "Play any section or export the whole sheet."
        }
        "تبدیل گفتار فارسی و انگلیسی روی همین دستگاه انجام می‌شود. فایل‌هایی که وارد می‌کنید در محل اصلی خود باقی می‌مانند." => {
            "Persian and English are processed locally. Imported files stay in place."
        }
        "رد کردن" => "Skip",
        "دسترسی میکروفون" => "Microphone access",
        "درج در برنامه‌ها" => "Type in other apps",
        "دسترسی صدای سیستم" => "System audio access",
        "میان‌بر جدید را فشار دهید…" => "Press your new shortcut…",
        "تغییر میان‌بر" => "Change shortcut",
        "پیش‌نمایش بدون ضبط" => "Preview without recording",
        "شروع نوشتن" => "Start writing",
        "بعدی" => "Next",
        "قبلی" => "Previous",
        "از یک برگه شروع کنید" => "Start with a sheet",
        "عنوان بنویسید یا تاریخ امروز را نگه دارید. با کلید ورود، نوشتن را شروع کنید. برگهٔ خالی در فهرست نمی‌ماند." => {
            "Give it a title or keep today’s date. Press Return to start writing. Empty drafts stay out of the sidebar."
        }
        "هر جا می‌نویسید، دیکته کنید" => "Dictate wherever you write",
        "یک بار میان‌بر را بزنید و صحبت کنید. با ضربهٔ بعدی، متن در کادر فعال نوشته می‌شود. برای پایان با رها کردن میان‌بر، دست‌کم یک ثانیه ضبط کنید. اگر امکان درج نباشد، متن کپی می‌شود." => {
            "Tap once to start and again to insert into the focused field. Hold for at least one second of recording and release to finish. If typing is unavailable the result goes to your clipboard."
        }
        "صدای کلاس را به برگه اضافه کنید" => "Add a lecture",
        "فایل صوتی یا ویدیو را روی برگه بکشید. کنار دکمهٔ ضبط، میکروفون یا صدای سیستم را برگزینید. برای ضبط یک برنامه، از فهرست صدای سیستم انتخابش کنید." => {
            "Drop a video or recording here. Choose a microphone or system audio beside Record. Select an app to record just its audio."
        }
        "با کلمه‌ها به صدا برگردید" => "Jump back to a word",
        "هنگام پخش، روی یک کلمه بزنید تا همان بخش را بشنوید. متن را ویرایش کنید و از پایین برگه، متن یا زیرنویس بگیرید." => {
            "Click a word during playback to hear that part. Edit the text and export Markdown or subtitles below."
        }
        "ضبط‌ها در اختیار شماست" => "Manage your recordings",
        "برای درج در برنامه‌های دیگر، تنظیمات دیکته را ببینید. با تعیین سقف، ضبط‌های قدیمیِ مازاد به سطل زباله می‌روند. متن و فایل‌های ورودی دست‌نخورده می‌مانند." => {
            "Set a limit to move older audio to Trash. Transcripts and imported files are kept."
        }
        "میکروفون پیدا نشد." => "No microphone found.",
        "دسترسی به میکروفون را بررسی کنید." => {
            "Check microphone permission."
        }
        "پخش این فایل ممکن نیست." => "Cannot play this file.",
        "فایل صوتی در مسیر قبلی پیدا نشد." => {
            "The audio file is missing from its original location."
        }
        "دسترسی به فایل صوتی ممکن نیست." => {
            "Access to the audio file was denied."
        }
        "خروجی صدا در دسترس نیست." => "Audio output is unavailable.",
        "فایل صوتی را اینجا رها کنید" => "Drop audio files here",
        "انتخاب فایل…" => "Choose files…",
        "ضبط زنده" => "Live recording",
        "صحبت کنید تا متن اینجا نمایش داده شود." => {
            "Start speaking to see your words here."
        }
        "رفتن به انتهای برگه" => "Jump to end",
        "در حال تبدیل به متن…" => "Transcribing…",
        "آماده‌سازی…" => "Preparing…",
        "صدا بایگانی شده است" => "Audio archived",
        "متن اصلی بازگردانی شد" => "Original restored",
        "توقف ضبط" => "Stop recording",
        "ضبط" => "Record",
        "خروجی" => "Export",
        "در حال جست‌وجو…" => "Searching…",
        "برگه‌ای پیدا نشد." => "No sheets found.",
        "امروز" => "Today",
        "دیروز" => "Yesterday",
        "هفت روز گذشته" => "Past seven days",
        "ماه گذشته" => "Past month",
        "پایان دیکته" => "Finish dictation",
        "پردازش روی این دستگاه" => "Processed on this device",
        "ضبط با میکروفون" => "Record microphone",
        "برای تبدیل به متن، فایل را رها کنید" => {
            "Drop a file to transcribe it"
        }
        "انجام شد" => "Done",
        "درخواست جای‌گذاری فرستاده شد · متن کپی شد" => {
            "Paste requested · Copy kept on clipboard"
        }
        "دسترسی" => "Allow",
        "کپی شد · دسترسی درج متن لازم است" => {
            "Copied · Allow typing in other apps"
        }
        "دیکته کامل نشد." => "Dictation failed.",
        "گفتاری شنیده نشد." => "No speech heard.",
        "فقط در تاریخچه ذخیره شد" => "Saved to history only",
        "دیکته لغو شد" => "Dictation cancelled",
        "کپی شد · برای درج، جای‌گذاری کنید" => {
            "Copied. Paste to insert."
        }
        "در حال نوشتن…" => "Writing…",
        "پیش‌نمایش دیکته" => "Dictation preview",
        "پایان" => "Finish",
        "در حال شنیدن" => "Listening",
        "شروع به صحبت کنید…" => "Start speaking…",
        "این یک نمونهٔ" => "Here is a",
        "دیکته است." => "sample dictation.",
        "زیرنویس برگه (SRT)" => "Sheet subtitles (SRT)",
        "صدای سیستم (همهٔ برنامه‌ها)" => "System audio (all apps)",
        "میکروفون و صدای سیستم (همهٔ برنامه‌ها)" => {
            "Microphone and system audio (all apps)"
        }
        "میان‌بر جدید را فشار دهید. برای لغو Esc را بزنید." => {
            "Press a new shortcut or Esc to cancel."
        }
        _ => s,
    }
}
