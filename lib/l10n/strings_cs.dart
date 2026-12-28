import '../state/biometrics.dart';
import 'strings.dart';

/// Czech language pack. Informal voice: the app is on first-name terms.
class StringsCs extends Strings {
  const StringsCs();

  @override
  String get code => 'cs';

  // --- login ---------------------------------------------------------------
  @override
  String get loginSubtitle => 'Připoj se ke své posádce';
  @override
  String get welcomeTitle => 'Vítej u Hobíků';
  @override
  String get welcomeWhat =>
      'Každý Hobík je jeden agent na tvém serveru s vlastním úkolem a pamětí.';
  @override
  String get welcomeTalk =>
      'Piš mu jako v chatu. Odpoví a umí sáhnout po nástrojích.';
  @override
  String get welcomeSafe =>
      'Než spustí něco riskantního, dá ti to ke schválení.';
  @override
  String get welcomeStart => 'Začít';
  @override
  String get serverLabel => 'Adresa serveru';
  @override
  String get serverInvalid =>
      'Zadej adresu serveru, třeba https://posadka.example.com';
  @override
  String get serverRequiresHttps =>
      'Použij zabezpečenou adresu serveru začínající https://.';
  @override
  String get usernameLabel => 'Uživatel';
  @override
  String get passwordLabel => 'Heslo';
  @override
  String get showPassword => 'Zobrazit heslo';
  @override
  String get hidePassword => 'Skrýt heslo';
  @override
  String get fieldRequired => 'Povinné';
  @override
  String get rememberPassword => 'Zapamatovat heslo';
  @override
  String get signIn => 'Přihlásit';
  @override
  String get savedPasswordExpired =>
      'Uložené heslo už neplatí, přihlas se znovu.';

  // --- errors --------------------------------------------------------------
  @override
  String get errorBadCredentials => 'Neplatné jméno nebo heslo.';
  @override
  String get errorNoPasswordLogin =>
      'Server nepodporuje přihlášení heslem (provider "basic").';
  @override
  String get errorTooManyAttempts => 'Příliš mnoho pokusů, chvíli počkej.';
  @override
  String get errorServerDown => 'Server je nedostupný (503).';
  @override
  String errorServer(String message) => 'Chyba serveru: $message';
  @override
  String errorUnreachable(String message) => 'Server nedostupný: $message';
  @override
  String errorTls(String message) => 'TLS chyba: $message';
  @override
  String get errorTimeout => 'Vypršel časový limit.';
  @override
  String get errorNotConnected => 'Aplikace není připojená k serveru.';
  @override
  String get errorConnectionClosed => 'Spojení se serverem se přerušilo.';
  @override
  String get errorBadServerUrl => 'Neplatná adresa serveru.';
  @override
  String get errorNoSessionCookie => 'Server nevrátil session cookie';

  // --- hob list ------------------------------------------------------------
  @override
  String get hobsTitle => 'Hobíci';

  @override
  String get discover => 'Objevit';
  @override
  String get pickHob => 'Vyber Hobíka vlevo';
  @override
  String get account => 'Účet';
  @override
  String get settings => 'Nastavení';
  @override
  String get markAllRead => 'Označit vše jako přečtené';
  @override
  String get signOut => 'Odhlásit';
  @override
  String get accounts => 'Účty';
  @override
  String get addServer => 'Přidat server';
  @override
  String get manageAccounts => 'Spravovat účty';
  @override
  String signOutFrom(String name) => 'Odhlásit z $name';
  @override
  String get accountName => 'Název účtu';
  @override
  String get accountNameHint => 'např. Doma, Práce';
  @override
  String get accountColor => 'Barva';
  @override
  String accountColorName(int i) => const [
    'zelená',
    'fialová',
    'oranžová',
    'modrá',
    'růžová',
    'jantarová',
  ][i % 6];
  @override
  String get signInAndSwitch => 'Přihlásit a přepnout';
  @override
  String get addServerHint => 'Účet se uloží, až se přihlášení povede.';
  @override
  String get tryDemo => 'Vyzkoušet demo bez serveru';
  @override
  String get demoAccountName => 'Demo';
  @override
  String get scanQr => 'Naskenovat QR kód serveru';
  @override
  String get enterManually => 'Zadat údaje ručně';
  @override
  String get back => 'Zpět';
  @override
  String get mobilePairingTitle => 'Připojit se k tomuto serveru?';
  @override
  String get signInInterrupted => 'Přihlášení bylo přerušeno. Zkus to znovu.';
  @override
  String get mobilePairingUnavailable =>
      'Posádku se nepodařilo připojit. Vytvoř nový kód na webu HobCrew.';
  @override
  String get mobilePairingSignInFailed =>
      'Kód prošel, ale přihlášení k posádce se nepodařilo.';
  @override
  String get desktopPairingStart => 'Spárovat přes HobCrew';
  @override
  String get desktopPairingTitle => 'Spárovat tento Mac';
  @override
  String get desktopPairingPasteTitle => 'Vlož párovací kód na web';
  @override
  String get desktopPairingInstructions =>
      'Na hobcrew.com otevři detail své posádky a rozbal „Připojit HobCrew na Macu“. Kód níže vlož do pole „Párovací kód z aplikace“.';
  @override
  String get desktopPairingCopyCode => 'Zkopírovat kód a otevřít web';
  @override
  String get desktopPairingCopyFailed =>
      'Kód se nepodařilo zkopírovat. Označ ho a zkopíruj ručně.';
  @override
  String get desktopPairingVerificationCode => 'Kontrolní kód';
  @override
  String get desktopPairingCompare =>
      'Srovnej tento kód s kontrolním kódem na webu. Pokud se shodují, klikni na webu na „Spárovat Mac“ a pak tady na „Dokončit párování“.';
  @override
  String get desktopPairingCheck => 'Dokončit párování';
  @override
  String get desktopPairingPending =>
      'Žádost zatím není potvrzená. Po potvrzení na webu to zkus znovu. '
      'Pokud vypršela, zavři toto okno a začni znovu.';
  @override
  String get desktopPairingCheckFailed =>
      'Párování se nepodařilo ověřit. Zkus to znovu.';
  @override
  String get scanTitle => 'Naskenujte QR kód';
  @override
  String get scanInstruction =>
      'Namiř fotoaparát na přihlašovací QR kód ze stránky své posádky. '
      'Pokud používáš vlastní server, naskenuj jeho přihlašovací QR kód.';
  @override
  String get scanNotPairing =>
      'Tento kód nejde použít k přihlášení. '
      'Naskenuj přihlašovací QR kód ze stránky posádky nebo z vlastního serveru.';
  @override
  String get scanNewerVersion =>
      'Kód je pro novější verzi aplikace. Aktualizujte HobCrew.';
  @override
  String get scanNoPermission =>
      'Fotoaparát není povolený. Povolte ho pro HobCrew v nastavení systému, nebo údaje zadejte ručně.';
  @override
  String get scanNoCamera =>
      'Fotoaparát tu nejde použít. Zadejte přihlašovací údaje ručně.';
  @override
  String get scanTorchOn => 'Zapnout světlo';
  @override
  String get scanTorchOff => 'Vypnout světlo';
  @override
  String get otherServer => 'Jiný server';
  @override
  String get savedAccounts => 'Uložené účty';
  @override
  String switchedTo(String name) => 'Přepnuto na $name';
  @override
  String get editAccount => 'Upravit účet';
  @override
  String get newPassword => 'Nové heslo';
  @override
  String get newPasswordHint => 'Prázdné ponechá uložené heslo.';
  @override
  String get accountSaved => 'Účet uložen';
  @override
  String get removeAccount => 'Odebrat účet';
  @override
  String removeAccountTitle(String name) => 'Odebrat $name?';
  @override
  String get removeAccountBody =>
      'Z tohoto zařízení zmizí uložené heslo a přihlášení. Hobíci na serveru zůstanou.';
  @override
  String get remove => 'Odebrat';
  @override
  String get accountActive => 'Aktivní';
  @override
  String get accountsHint =>
      'Připojený je jen aktivní účet a jen ten posílá upozornění.';
  @override
  String get dragToReorder => 'Přetažením změníte pořadí';
  @override
  String get searchEverything => 'Vše';
  @override
  String get searchMessages => 'Zprávy';
  @override
  String get inMessages => 'Ve zprávách';
  @override
  String get findingMessages => 'Hledám ve zprávách…';
  @override
  String get nothingFound => 'Nic jsme nenašli';
  @override
  String get searchHint => 'Zkus kratší výraz nebo jiné slovo.';
  @override
  String get searchMissing => 'Tahle zpráva není v načtené historii.';
  @override
  String get searchOlderMessages => 'Načíst starší zprávy';
  @override
  String get searchLoadFailed => 'Zprávy se nepodařilo načíst.';
  @override
  String get searchChat => 'Otevřít chat';
  @override
  String get searchUnavailable => 'Některé chaty se nepodařilo prohledat.';
  @override
  String searchOneFailed(String name) =>
      'Chat s Hobíkem $name se nepodařilo prohledat.';
  @override
  String get searchHobs => 'Hledat Hobíky a zprávy';
  @override
  String get clearSearch => 'Vymazat hledání';
  @override
  String get searchModels => 'Hledat model';
  @override
  String get noModelMatches => 'Žádný model neodpovídá hledání.';
  @override
  String get retry => 'Zkusit znovu';
  @override
  String get noHobs => 'Založ prvního, dej mu jméno a napiš, s čím má pomáhat.';
  @override
  String get noHobsTitle => 'Zatím tu není žádný Hobík';
  @override
  String get hobsLoadFailed => 'Hobíky se nepodařilo načíst';
  @override
  String get pickHobHint => 'Nového založíš přes + nahoře v seznamu.';
  @override
  String get noMatches => 'Filtru nic neodpovídá.';
  @override
  String get working => 'pracuje';
  @override
  String get noMessagesYet => 'Zatím bez zpráv';
  @override
  String get connected => 'Připojeno';
  @override
  String get connecting => 'Připojuji…';
  @override
  String get disconnected => 'Odpojeno';
  @override
  String get folderFallback => 'Složka';
  @override
  String get unassigned => 'Nezařazení';
  @override
  String get renameFolder => 'Přejmenovat';
  @override
  String get renameFolderTitle => 'Přejmenovat složku';
  @override
  String get folderNameLabel => 'Název složky';
  @override
  String get save => 'Uložit';
  @override
  String get cancel => 'Zrušit';
  @override
  String get renameFolderFailed =>
      'Složku se nepodařilo přejmenovat. Zkuste to znovu.';
  @override
  String get folderOptions => 'Možnosti složky';
  @override
  String get moveFolder => 'Přesunout složku';

  // --- hob menu ------------------------------------------------------------
  @override
  String hobMenuLabel(String hob) => 'Možnosti: $hob';
  @override
  String get pinHob => 'Připnout';
  @override
  String get unpinHob => 'Odepnout';
  @override
  String get hideHob => 'Skrýt';
  @override
  String get unhideHob => 'Zobrazit v seznamu';
  @override
  String get moveToFolder => 'Přesunout do složky';
  @override
  String get removeFromFolder => 'Vyjmout ze složky';
  @override
  String get newFolder => 'Nová složka…';
  @override
  String get newFolderTitle => 'Nová složka';
  @override
  String get hiddenHobs => 'Skrytí Hobíci';
  @override
  String hobHidden(String hob) => '$hob je skrytý';
  @override
  String get undo => 'Zpět';
  @override
  String get hobChangeFailed => 'Změnu se nepodařilo uložit. Zkuste to znovu.';
  @override
  String get deleteHob => 'Smazat';
  @override
  String deleteHobTitle(String hob) => 'Smazat Hobíka $hob?';
  @override
  String get deleteHobMessage =>
      'Ze serveru zmizí jeho profil i s nastavením, pamětí, dovednostmi a konverzacemi. Nejde to vrátit.';
  @override
  String hobDeleted(String hob) => 'Hobík $hob je smazaný';
  @override
  String get duplicateHob => 'Duplikovat';
  @override
  String hobCopyTitle(String hob) => '$hob (kopie)';
  @override
  String hobDuplicating(String hob) => 'Kopíruji Hobíka $hob…';
  @override
  String hobDuplicated(String copy) => 'Hobík $copy je vytvořený';
  @override
  String hobDuplicateFailed(String reason) =>
      'Hobíka se nepodařilo zkopírovat: $reason';
  @override
  String get hobDuplicateNoName => 'Pro kopii není volné jméno.';
  @override
  String get hobGroupsMenu => 'Skupinové chaty…';
  @override
  String hobGroupsTitle(String hob) => 'Skupinové chaty Hobíka $hob';
  @override
  String get hobNoGroups => 'Hobík zatím není v žádném skupinovém chatu.';
  @override
  String newGroupWith(String hob) => 'Nová skupina s Hobíkem $hob';
  @override
  String get hobGroupsHint =>
      'Členy existující skupiny server měnit nedovoluje. Pro jiné složení '
      'založ novou skupinu.';
  @override
  String hobDeleteFailed(String reason) =>
      'Hobíka se nepodařilo smazat: $reason';

  // --- hob profile ---------------------------------------------------------
  @override
  String get hobProfile => 'Profil Hobíka';
  @override
  String editHob(String hob) => 'Upravit profil: $hob';
  @override
  String get appearance => 'Vzhled';
  @override
  String get blobFaceLabel => 'Obličej';
  @override
  String get randomizeFace => 'Jiný obličej';
  @override
  String get shapeLabel => 'Klasický tvar';
  @override
  String get colorLabel => 'Barva';
  @override
  String get byName => 'Podle jména';
  @override
  String get autoLabel => 'Auto';
  @override
  String get hobTitleLabel => 'Název';
  @override
  String get hobDescriptionLabel => 'Popis';
  @override
  String get hobDescriptionHint => 'S čím má Hobík pomáhat?';
  @override
  String get modelSection => 'Model';
  @override
  String get providerLabel => 'Poskytovatel';
  @override
  String get modelLabel => 'Model';

  @override
  String get chooseModel => 'Vyber model';
  @override
  String get inheritModel => 'Zdědit z výchozího profilu';
  @override
  String get modelRequired => 'Vyplňte poskytovatele i model.';
  @override
  String get soulSection => 'SOUL.md';
  @override
  String get profileSection => 'Jméno a popis';
  @override
  String get editSoul => 'Upravit';
  @override
  String get soulEmpty =>
      'Zatím prázdné. Napiš, kdo Hobík je a jak má pracovat.';
  @override
  String get done => 'Hotovo';
  @override
  String get soulHint => 'Persona a trvalé pokyny Hobíka';
  @override
  String get setupLoadFailed =>
      'Model a SOUL.md se nepodařilo načíst. Zbytek profilu upravit lze.';
  @override
  String get confirmModelTitle => 'Přepnout model?';
  @override
  String get confirmModelFallback => 'Server žádá potvrzení změny modelu.';
  @override
  String get switchModel => 'Přepnout';
  @override
  String hobSaved(String hob) => 'Profil $hob je uložený';
  @override
  String hobSaveFailed(String reason) => 'Uložení se nepovedlo: $reason';
  @override
  String get hobSaveRefused => 'Server změnu odmítl. Zkuste to znovu.';
  @override
  String get discardChangesTitle => 'Zahodit neuložené změny?';
  @override
  String get discardChanges => 'Zahodit';
  @override
  String get keepEditing => 'Pokračovat';

  // --- new hob -------------------------------------------------------------
  @override
  String get newHob => 'Nový Hobík';
  @override
  String get addHobTitle => 'Přidat Hobíka';
  @override
  String get customHob => 'Vlastní Hobík';
  @override
  String get createCustomHob => 'Vytvořit Hobíka';
  @override
  String get newHobNameLabel => 'Jméno';
  @override
  String get newHobNameHint => 'Třeba Účetní Péťa';
  @override
  String get hobHandleLabel => 'Identifikátor';
  @override
  String get editHobHandle => 'Upravit identifikátor';
  @override
  String get hobHandleHelp =>
      'Pro @zmínky a název profilu na serveru. Později už nejde změnit.';
  @override
  String get hobHandleInvalid =>
      'Jen malá písmena bez diakritiky, čísla, - a _. Na začátku písmeno nebo číslo.';
  @override
  String get hobHandleTaken => 'Tenhle identifikátor už má jiný Hobík.';
  @override
  String hobCreated(String hob) => 'Hobík $hob je na světě';
  @override
  String hobCreateFailed(String reason) =>
      'Hobíka se nepodařilo vytvořit: $reason';

  // --- chat ----------------------------------------------------------------
  @override
  String get scheduledJobs => 'Naplánované úlohy';
  @override
  String get connectionLost =>
      'Spojení se serverem přerušeno, připojuji znovu…';
  @override
  String get reconnectNow => 'Teď';
  @override
  String get loadingMessages => 'Načítám zprávy';

  // --- offline -------------------------------------------------------------
  @override
  String get offlineTitle => 'Nejste připojeni k internetu';
  @override
  String get offlineShort => 'Bez připojení';
  @override
  String get noSavedMessages =>
      'V tomto zařízení nejsou uložené zprávy z tohoto chatu.';
  @override
  String offlineHint({required bool phone}) => phone
      ? 'Zapněte Wi-Fi nebo mobilní data.'
      : 'Připojte se k Wi-Fi nebo k síti.';
  @override
  String get offlineRetry => 'Zkusit znovu';
  @override
  String get offlineChecking => 'Ověřuji…';
  @override
  String newMessages(int n) => switch (n) {
    1 => '1 nová',
    2 || 3 || 4 => '$n nové',
    _ => '$n nových',
  };
  @override
  String get jumpToEnd => 'Na konec';
  @override
  String get tryAgain => 'Znovu';
  @override
  String get openingChat => 'Otevírám chat s Hobíkem…';
  @override
  String get loadingNewMessages => 'Načítám nové zprávy…';
  @override
  String workingOn(String? status) =>
      status != null ? 'pracuje · $status' : 'pracuje…';
  @override
  String get workingInBackground => 'pracuje na pozadí';
  @override
  String activeAgo(String age) => 'aktivní $age';
  @override
  String activeSince(DateTime t, {DateTime? now}) {
    final d = (now ?? DateTime.now()).difference(t);
    if (d.inMinutes < 1) return 'aktivní právě teď';
    if (d.inHours < 1) return 'aktivní před ${d.inMinutes} min';
    if (d.inDays < 1) return 'aktivní před ${d.inHours} h';
    if (d.inDays == 1) return 'aktivní včera';
    if (d.inDays < 7) return 'aktivní před ${d.inDays} dny';
    return 'naposledy aktivní ${shortDate(t)}';
  }

  @override
  String get chatMenu => 'Další možnosti';
  @override
  String get a11yPinned => 'připnutý';
  @override
  String get a11yUnread => 'nepřečteno';
  @override
  String a11yUnreadMessages(int count) => switch (count) {
    > 99 => 'více než 99 nepřečtených zpráv',
    1 => '1 nepřečtená zpráva',
    >= 2 && <= 4 => '$count nepřečtené zprávy',
    _ => '$count nepřečtených zpráv',
  };
  @override
  String messageFrom(String who) => '$who:';
  @override
  String get toolsUsed => 'Použité nástroje';
  @override
  String get timeline => 'Časová osa';
  @override
  String get timelineSubtitle => 'Tvoje zprávy v této konverzaci';
  @override
  String get timelineEmpty => 'Zatím tu nejsou žádné zprávy';
  @override
  String get timelineEmptyHint =>
      'Až něco napíšeš, uvidíš tu své zprávy seřazené podle dnů.';
  @override
  String get timelineBack => 'Zpět do chatu';
  @override
  String get timelineFailed => 'Časovou osu se nepodařilo načíst.';
  @override
  String get timelineMissing =>
      'Zprávu se nepodařilo otevřít. Obnov seznam a zkus to znovu.';
  @override
  String get timelineUnavailable =>
      'Na tomto serveru není časová osa dostupná.';
  @override
  String get timelineRefresh => 'Obnovit seznam';
  @override
  String get timelineMore => 'Další zprávy najdeš na časové ose.';
  @override
  String get searchInChat => 'Hledat v konverzaci';
  @override
  String get searchNone => 'Nic';
  @override
  String searchCount(int at, int of) => '$at z $of';
  @override
  String get searchOlder => 'Starší výskyt';
  @override
  String get searchNewer => 'Novější výskyt';
  @override
  String get linkLabel => 'Odkaz';
  @override
  String get fileLabel => 'Soubor';
  @override
  String get resizeList => 'Šířka seznamu, táhni do stran';
  @override
  String writeTo(String hob) => 'Napiš zprávu pro $hob';
  @override
  String get interruptedTag => 'přerušeno';
  @override
  String get voiceCallStart => 'Zahájit hovor';
  @override
  String get voiceCallEnd => 'Ukončit hovor';
  @override
  String get voiceCallListening => 'Poslouchám';
  @override
  String get voiceCallAutoSend => 'Po pauze se zpráva odešle.';
  @override
  String get voiceCallAwaitingInput => 'Čekám na tvoje rozhodnutí';
  @override
  String get voiceCallDialing => 'Vytáčení…';
  @override
  String get voiceCallWaiting => 'Čekám na odpověď';
  @override
  String get voiceCallSpeaking => 'Hob mluví';
  @override
  String get voiceCallMicOff => 'Mikrofon je vypnutý.';

  @override
  String get voiceCallSpeakToInterrupt => 'Můžeš mi skočit do řeči.';
  @override
  String get voiceCallPaused => 'Mikrofon se vypnul';
  @override
  String get voiceCallMute => 'Ztlumit';
  @override
  String get voiceCallHangUp => 'Zavěsit';
  @override
  String get voiceCallEnableMicrophone => 'Zapnout mikrofon';
  @override
  String get voiceCallNotReady => 'Hovor zatím nelze zahájit';
  @override
  String get voiceCallNeedsVoice =>
      'V nastavení zařízení vyber nebo stáhni hlas pro jazyk aplikace.';
  @override
  String get voiceCallOutputMuted =>
      'Zvyš hlasitost nebo zruš ztlumení, abys Hoba slyšel.';
  @override
  String get voiceCallOutputUnavailable =>
      'V nastavení zvuku vyber reproduktor nebo připoj sluchátka.';
  @override
  String get voiceCallPrepareFailed =>
      'Zvuk se nepodařilo připravit. Zkus to znovu.';
  @override
  String get voiceCallUnavailable =>
      'Hovor se ukončil. Odpověď zkontroluj v chatu.';

  @override
  String get voicePreparing => 'Připravuji mikrofon…';
  @override
  String get voiceFinishing => 'Ukončuji diktování…';
  @override
  String get voiceMicrophone =>
      'Povol HobCrew mikrofon a rozpoznávání řeči v nastavení zařízení.';
  @override
  String get voiceDictationUnavailable =>
      'Diktování v tomto jazyce teď není dostupné. Zprávu můžeš napsat.';
  @override
  String get voiceNoWords => 'Nic jsem nezachytil. Zkus to znovu.';
  @override
  String get voiceReadMessage => 'Přečíst nahlas';
  @override
  String get voiceStopReading => 'Zastavit předčítání';
  @override
  String get hobSpeechSettings => 'Hlas a jazyk';
  @override
  String get hobSpeechLanguage => 'Jazyk předčítání';
  @override
  String get hobSpeechVoice => 'Hlas';
  @override
  String get hobSpeechAppLanguage => 'Podle jazyka aplikace';
  @override
  String get hobSpeechDefaultVoice => 'Výchozí hlas';
  @override
  String get hobSpeechPreview => 'Poslechnout ukázku';
  @override
  String get hobSpeechSample => 'Ahoj! Takhle ti budu číst svoje odpovědi.';
  @override
  String get hobSpeechLoading => 'Načítám hlasy…';
  @override
  String get hobSpeechLoadFailed => 'Nastavení hlasu se nepodařilo načíst.';
  @override
  String get hobSpeechSaveFailed =>
      'Nastavení hlasu se nepodařilo uložit. Zkus to znovu.';
  @override
  String get hobSpeechMissingVoice =>
      'Vybraný hlas není dostupný. Použije se výchozí.';
  @override
  String get hobSpeechMissingLanguage =>
      'Pro vybraný jazyk tu nejsou žádné hlasy na výběr.';
  @override
  String hobSpeechVoiceNumber(int number) => 'Hlas $number';
  @override
  String get voiceReadingUnavailable =>
      'Zprávu se nepodařilo přečíst. Zkontroluj hlas pro tento jazyk v nastavení zařízení.';

  @override
  String get copy => 'Kopírovat';
  @override
  String get copied => 'Zkopírováno';
  @override
  String get thinking => 'Přemýšlí…';
  @override
  String get insertPrompt => 'Vložit';
  @override
  String get messageHint => 'Napiš zprávu';
  @override
  String get stop => 'Zastavit';
  @override
  String get send => 'Odeslat';

  @override
  String get queueSend => 'Do fronty';

  @override
  String get queueSendFull => 'Zařadit do fronty';

  @override
  String get queueSendHint => 'Bot zprávu vezme po dokončení odpovědi.';

  @override
  String get sendOptions => 'Možnosti odeslání';

  @override
  String get queuedMessage => 'Ve frontě';

  @override
  String get queueUnconfirmed => 'Zařazení zprávy se nepodařilo potvrdit.';

  @override
  String get steerReply => 'Doplnit aktuální odpověď';

  @override
  String get steerReplyHint => 'Předat text do rozpracované odpovědi.';

  @override
  String get steerUnavailable =>
      'Aktuální odpověď už nelze doplnit. Zkus zprávu zařadit do fronty.';

  @override
  String get steerUnconfirmed =>
      'Doplnění se nepodařilo potvrdit. Zkontroluj chat před dalším odesláním.';

  @override
  String steerAccepted(String text) => 'Doplněno do odpovědi: $text';

  // Attachments and sharing
  @override
  String get addAttachment => 'Přidat přílohu';
  @override
  String get takePhoto => 'Vyfotit';
  @override
  String get choosePhotos => 'Vybrat fotky';
  @override
  String get chooseFiles => 'Vybrat soubory';
  @override
  String get addLink => 'Přidat odkaz';
  @override
  String get pasteImage => 'Vložit obrázek ze schránky';
  @override
  String get noImageInClipboard => 'Ve schránce není žádný obrázek.';
  @override
  String get linkHint => 'https://…';
  @override
  String get linkInvalid =>
      'Zadej celou adresu začínající http:// nebo https://';
  @override
  String get add => 'Přidat';
  @override
  String get removeAttachment => 'Odebrat přílohu';
  @override
  String uploadFailed(Object error) => 'Nahrání selhalo: $error';
  @override
  String get uploadNoPath => 'Server nevrátil cestu k nahranému souboru.';
  @override
  String get groupAttachmentUploadFailed =>
      'Soubor se nepodařilo přidat do skupinového chatu.';
  @override
  String get groupAttachmentsUnavailable =>
      'Tento server Hermes nepodporuje přidávání souborů do skupiny.';
  @override
  String get groupAttachmentLimits =>
      'Do zprávy můžeš přidat až 8 souborů o celkové velikosti nejvýše 25 MB.';
  @override
  String get groupAttachmentDownloadFailed =>
      'Soubor se nepodařilo otevřít. Zkus to znovu.';
  @override
  String attachmentTooLarge(int mb) => 'Soubor je větší než $mb MB.';
  @override
  String pickFailed(Object error) => 'Výběr se nepodařilo otevřít: $error';
  @override
  String get waitForUploads => 'Počkej, až se přílohy nahrají';
  @override
  String get linkOpenFailed => 'Odkaz se nepodařilo otevřít.';
  @override
  String loadRemoteImageFrom(String source) => 'Načíst obrázek z $source';
  @override
  String get remoteImageLoadFailed => 'Obrázek se nepodařilo načíst.';
  @override
  String get shareTitle => 'Poslat Hobíkovi';
  @override
  String shareSummary(int count) => switch (count) {
    1 => '1 položka se vloží do konverzace. Odeslání je na tobě.',
    2 ||
    3 ||
    4 => '$count položky se vloží do konverzace. Odeslání je na tobě.',
    _ => '$count položek se vloží do konverzace. Odeslání je na tobě.',
  };
  @override
  String get shareNoHobs => 'Zatím tu nejsou žádní Hobíci.';
  @override
  String get modelTooltip => 'Model téhle konverzace';
  @override
  String get sessionModelTitle => 'Model téhle konverzace';
  @override
  String get sessionModelHint =>
      'Platí jen pro tuhle konverzaci. Hobík si nechá svůj výchozí model.';
  @override
  String get hobDefaultTag => 'Výchozí model Hobíka';
  @override
  String get useHobDefaultModel => 'Použít výchozí model Hobíka';
  @override
  String get sessionModelTag => 'jen tahle konverzace';
  @override
  String modelSwitchDeferred(String model) =>
      '$model převezme po dokončení rozepsané odpovědi.';
  @override
  String get modelsUnavailable => 'Seznam modelů se nepodařilo načíst.';
  @override
  String get reasoningLevel => 'Úroveň uvažování';
  @override
  String get chatSettings => 'Nastavení konverzace';
  @override
  String get approvalHeading => 'Schvalování příkazů';
  @override
  String get approvalScope =>
      'Platí pro celého Hobíka, ne jen pro tuhle konverzaci.';
  @override
  String get reasoning => 'Uvažování';
  @override
  String get approvalModeTooltip =>
      'Schvalování nebezpečných příkazů (platí pro celého Hobíka)';
  @override
  String approvalModeLabel(String mode) => switch (mode) {
    'manual' => 'Ručně',
    'smart' => 'Chytře',
    'off' => 'Bez ptaní',
    _ => 'Schvalování',
  };
  @override
  String approvalModeHint(String mode) => switch (mode) {
    'manual' => 'Na každý nebezpečný příkaz se zeptá',
    'smart' => 'Bezpečné schválí sám, ptá se jen u rizikových',
    'off' => 'Nic neschvaluje, spouští vše hned',
    _ => mode,
  };
  @override
  String approvalTitle(String? tool) =>
      'Hobík žádá o schválení${tool != null ? ' ($tool)' : ''}';
  @override
  String questionChoice(String choice) =>
      choice.replaceFirst(_recommendedSuffix, ' (doporučeno)');

  static final _recommendedSuffix = RegExp(
    r'\s+\(recommended\)\s*$',
    caseSensitive: false,
  );

  // Match whole Hermes reasons only. Never hide additional server warnings.
  @override
  String approvalRisk(String description) => switch (description.trim()) {
    'world/other-writable permissions' =>
      'Příkaz může povolit zápis všem uživatelům.',
    'recursive world/other-writable (long flag)' =>
      'Příkaz může všem povolit zápis i do souborů v podsložkách.',
    'recursive delete' ||
    'recursive delete (long flag)' ||
    'recursive delete (flags after operands)' =>
      'Příkaz může smazat složku i s celým obsahem.',
    'overwrite system config' => 'Příkaz může přepsat nastavení systému.',
    'stop/restart system service' =>
      'Příkaz může zastavit nebo restartovat systémovou službu.',
    'pipe remote content to shell' =>
      'Příkaz může rovnou spustit kód stažený z internetu.',
    'SQL DELETE without WHERE' ||
    'SQL TRUNCATE' => 'Příkaz může smazat všechny řádky v tabulce.',
    _ => description,
  };

  @override
  String get approvalFullCommand => 'Celý příkaz';
  @override
  String get approvalShowFullCommand => 'Zobrazit celý příkaz';
  @override
  String get approvalCommandHiddenCharacters =>
      'Skryté znaky, které mění směr textu, jsou označené v závorkách.';
  @override
  String get allowOnce => 'Povolit jednou';
  @override
  String get allowSession => 'Povolit v konverzaci';
  @override
  String get allowAlways => 'Povolit vždy';
  @override
  String get deny => 'Zamítnout';
  @override
  String get hobAsks => 'Hobík se ptá';
  @override
  String get quoteMessage => 'Citovat zprávu';
  @override
  String get removeQuote => 'Zrušit citaci';
  @override
  String get showQuoted => 'Přejít na původní zprávu';
  @override
  String get quoteUnavailable => 'Původní zpráva není v načtené historii.';
  @override
  String get restoredQuestion => 'Obnovená otázka';
  @override
  String timeLeft(String time) => 'Zbývá $time';
  @override
  String get promptExpired => 'Čas na odpověď vypršel.';
  @override
  String get promptResolved => 'Požadavek už byl vyřízen.';
  @override
  String get approvalWaiting => 'Čeká na tvé schválení';
  @override
  String get clarifyWaiting => 'Odpověz a bude pokračovat';
  @override
  String get orOwnAnswer => 'nebo vlastní odpověď';
  @override
  String get answerHint => 'Odpověď';
  @override
  String get skip => 'Přeskočit';
  @override
  String get answer => 'Odpovědět';

  @override
  String? toolLabel(String tool) => switch (tool) {
    'message_agent' || 'send_message' => 'zpráva agentovi',
    'skill_view' || 'skills_list' || 'skill_load' => 'skill',
    'terminal' || 'execute_code' => 'příkaz',
    'web_search' => 'hledání na webu',
    'web_extract' || 'browser_navigate' => 'web',
    'read_file' || 'search_files' => 'soubory',
    'write_file' || 'patch' => 'úprava souboru',
    'clarify' => 'dotaz',
    'cronjob' => 'naplánovaná úloha',
    'todo' => 'úkoly',
    'memory' => 'paměť',
    'delegate_task' => 'delegace',
    _ => null,
  };

  // --- chat state ----------------------------------------------------------
  @override
  String openChatFailed(Object e) => 'Nepodařilo se otevřít konverzaci: $e';
  @override
  String recoverFailed(Object e) => 'Obnovení po výpadku spojení selhalo: $e';
  @override
  String get chatNotReady => 'Konverzace není připravená.';
  @override
  String interruptFailed(Object e) => 'Přerušení selhalo: $e';
  @override
  String modelChangeFailed(Object e) => 'Přepnutí modelu selhalo: $e';
  @override
  String reasoningChangeFailed(Object e) =>
      'Změna úrovně uvažování selhala: $e';
  @override
  String approvalModeChangeFailed(Object e) =>
      'Změna režimu schvalování selhala: $e';
  @override
  String approvalAnswerFailed(Object e) => 'Odpověď na schválení selhala: $e';
  @override
  String clarifyAnswerFailed(Object e) => 'Odpověď na dotaz selhala: $e';
  @override
  String preparingTool(String? tool) => 'Připravuje ${tool ?? 'nástroj'}…';
  @override
  String get unknownError => 'Neznámá chyba';
  @override
  String get interruptedNotice => 'Přerušeno';
  @override
  String get replyFailed => 'Odpověď skončila chybou';

  // --- group chats ---------------------------------------------------------
  @override
  String get groupChats => 'Skupinové chaty';
  @override
  String get newGroupChat => 'Nový skupinový chat';
  @override
  String get groupPickTitle => 'Nová skupina';
  @override
  String get groupPickHint => 'Vyber 2 až 6 Hobíků, kteří budou spolu mluvit.';
  @override
  String get groupNameLabel => 'Název skupiny';
  @override
  String groupPickCount(int picked, int max) =>
      'Vybráno $picked z nejvýš $max, aspoň 2.';
  @override
  String get create => 'Vytvořit';
  @override
  String get groupCreateFailed => 'Skupinový chat se nepodařilo vytvořit.';
  @override
  String groupLoadFailed(String reason) =>
      'Skupinový chat se nepodařilo načíst: $reason';
  @override
  String get groupSendUnconfirmed =>
      'Server zprávu nepotvrdil. Zkontroluj chat a případně ji pošli znovu.';
  @override
  String get groupDisbandUnconfirmed =>
      'Server ukončení skupiny nepotvrdil. Zkus to znovu.';
  @override
  String groupMembers(int n) => switch (n) {
    1 => '1 Hobík',
    >= 2 && <= 4 => '$n Hobíci',
    _ => '$n Hobíků',
  };
  @override
  String get groupMessageHint => 'Napiš skupině, @zmínkou úkol přidělíš';
  @override
  String get groupEmpty => 'Napiš první zprávu, odpoví ti všichni Hobíci.';
  @override
  String get groupOptions => 'Možnosti skupiny';

  @override
  String get groupAddMember => 'Přidat Hobíka';
  @override
  String get groupAddMemberUnavailable => 'Teď nelze přidat Hobíka';
  @override
  String get groupAddMemberUnconfirmed =>
      'Server přidání nepotvrdil. Zkontroluj členy skupiny.';
  @override
  String get groupAddMemberFailed =>
      'Hobíka se nepodařilo přidat. Zkontroluj členy a zkus to znovu.';
  @override
  String get groupAddMemberEmpty =>
      'Všichni dostupní Hobíci už jsou ve skupině.';
  @override
  String groupAddMemberTitle(String name) => 'Přidat do skupiny Hobíka $name?';
  @override
  String get groupAddMemberHistory =>
      'Historie zůstane v tomto chatu. Nový Hobík může dostat nedávné zprávy jako kontext.';
  @override
  String groupMemberAdded(String name) => '$name je ve skupině';
  @override
  String get newGroupFromChat => 'Nová skupina z tohoto chatu';
  @override
  String get newGroupFromChatHint =>
      'Vyber Hobíky pro nový chat. Dosavadní zprávy zůstanou v původním chatu.';
  @override
  String get renameGroup => 'Přejmenovat';
  @override
  String get renameGroupTitle => 'Přejmenovat skupinu';
  @override
  String get disbandGroup => 'Ukončit skupinu';
  @override
  String get disbandGroupBody =>
      'Skupinový chat se ukončí na všech zařízeních. Konverzace Hobíků v '
      'něm skončí a nedá se obnovit.';
  @override
  String get disband => 'Ukončit';
  @override
  String get groupDisbanded => 'Tento skupinový chat byl ukončen.';
  @override
  String get you => 'Ty';
  @override
  String mention(String handle) => 'Oslovit @$handle';
  @override
  String get memberWaits => 'čeká na tebe';
  @override
  String memberStateLabel(String state) => switch (state) {
    'queued' => 've frontě',
    'working' => 'pracuje',
    'replied' => 'odpověděl',
    'passed' => 'mlčí',
    'failed' => 'selhal',
    'cancelled' => 'zastaven',
    _ => 'čeká',
  };
  @override
  String get roundCapped => 'Hobíci došli na limit kol.';
  @override
  String get continueRound => 'Pokračovat';
  @override
  String turnFailed(String member, String? reason) =>
      reason == null || reason.isEmpty
      ? '$member neodpověděl.'
      : '$member neodpověděl: $reason';
  @override
  String get turnCancelled => 'Zastaveno.';
  @override
  String memberAsks(String member) => '$member žádá o schválení';
  @override
  String memberFailed(String member) => 'Tah Hobíka $member selhal';
  @override
  String get discardTurn => 'Zahodit';
  @override
  String groupWorking(String members) => 'pracuje: $members';

  // --- scheduled jobs ------------------------------------------------------
  @override
  String get refresh => 'Obnovit';
  @override
  String jobsLoadFailed(Object? e) => 'Úlohy se nepodařilo načíst: $e';
  @override
  String get noJobs => 'Hobík nemá žádné naplánované úlohy.';
  @override
  String nextRun(String when) => 'Další běh: $when';
  @override
  String get paused => 'Pozastaveno';
  @override
  String lastRun(String when) => 'Poslední běh: $when';
  @override
  String get failedTag => 'chyba';
  @override
  String get jobFallback => 'Úloha';
  @override
  String get newJob => 'Nová úloha';
  @override
  String get jobName => 'Název';
  @override
  String get jobNameHint => 'Ranní přehled';
  @override
  String get jobPrompt => 'Co má Hobík udělat';
  @override
  String get jobPromptHint =>
      'Projdi nepřečtené e-maily a pošli mi pět nejdůležitějších.';
  @override
  String get whenToRun => 'Kdy spouštět';
  @override
  String get freqOnce => 'Jednou, za…';
  @override
  String get freqHourly => 'Každou hodinu';
  @override
  String get freqDaily => 'Každý den';
  @override
  String get freqWeekdays => 'Ve všední dny';
  @override
  String get freqWeekly => 'Každý týden';
  @override
  String get freqMonthly => 'Každý měsíc';
  @override
  String get freqInterval => 'Opakovaně po…';
  @override
  String get freqAdvanced => 'Vlastní (cron)';
  @override
  String get atTime => 'V čase';
  @override
  String get onDay => 'Den';
  @override
  String get dayOfMonth => 'Den v měsíci';
  @override
  String get inHowLong => 'Za';
  @override
  String get everyHowOften => 'Každých';
  @override
  String get unitMinutes => 'minut';
  @override
  String get unitHours => 'hodin';
  @override
  String get unitDays => 'dní';
  @override
  List<String> get weekdaysShort => const [
    'po',
    'út',
    'st',
    'čt',
    'pá',
    'so',
    'ne',
  ];
  @override
  String get cronExpression => 'Cron výraz';
  @override
  String get cronInvalid => 'Zadej pět polí, třeba 0 9 * * 1-5.';
  @override
  String get numberInvalid => 'Zadej celé číslo od 1.';
  @override
  String get stopAfter => 'Skončit po počtu běhů';
  @override
  String get stopAfterHelper => 'Prázdné pole znamená bez konce.';
  @override
  String get deliverTo => 'Kam poslat výsledek';
  @override
  String get deliverHistory => 'Jen do historie běhů';
  @override
  String deliverChat(String hob) =>
      'Do chatu Hobíka $hob, který na výsledek odpoví';
  @override
  String get continuity => 'Navazovat na předchozí běh';
  @override
  String get continuityHelper =>
      'Každý běh uvidí výstup toho minulého, takže nehlásí nic dvakrát.';
  @override
  String get createJob => 'Vytvořit úlohu';
  @override
  String jobCreated(String name) => 'Úloha $name je naplánovaná';
  @override
  String get jobCreateFailed => 'Úlohu se nepodařilo vytvořit.';
  @override
  String get runNow => 'Spustit teď';
  @override
  String get runStarted => 'Úloha běží';
  @override
  String get runningNow => 'Právě běží';
  @override
  String get stopRun => 'Zastavit běh';
  @override
  String get stopRunTitle => 'Zastavit tento běh?';
  @override
  String stopRunMessage(String name) =>
      'Zastavíš jen aktuální běh úlohy „$name“.';
  @override
  String get keepRunning => 'Nechat běžet';
  @override
  String runSince(String time) => 'Od $time';
  @override
  String get cronStopping => 'Zastavuji…';
  @override
  String get cronSent => 'Žádost odeslána';
  @override
  String get cronWaiting => 'Zastavení může chvíli trvat.';
  @override
  String get cronStopped => 'Běh zastaven';
  @override
  String get cronStoppedTag => 'Zastaveno';
  @override
  String get cronFinished => 'Běh dokončen';
  @override
  String get cronFinishedTag => 'Dokončeno';
  @override
  String get cronDelivered => 'Doručeno';
  @override
  String get cronQueued => 'Čeká na doručení';
  @override
  String get cronDeliveryFailed => 'Doručení selhalo';
  @override
  String get cronDeliveredInfo =>
      'Úloha se dokončila a výsledek dorazil do chatu.';
  @override
  String get cronQueuedInfo =>
      'Úloha se dokončila. Výsledek čeká na odeslání do chatu.';
  @override
  String get cronDeliveryFailedInfo =>
      'Úloha se dokončila, ale výsledek se nepodařilo doručit do chatu.';
  @override
  String get cronRunAgainHint =>
      '„Spustit teď“ zopakuje celou úlohu včetně přípravy výsledku.';
  @override
  String get cronCheckHint =>
      'Stav můžeš ověřit bez opětovného spuštění úlohy.';
  @override
  String get cronGotIt => 'Rozumím';
  @override
  String get cronFailed => 'Běh se nezdařil';
  @override
  String get cronUnknown => 'Stav se nepodařilo ověřit';
  @override
  String get cronCheck => 'Ověřit stav';
  @override
  String get cronUnsupported => 'Tento server nepodporuje zastavení běhu.';
  @override
  String get cronChanged => 'Původní běh už není aktivní.';
  @override
  String cronNext(String when) => 'Další spuštění $when';
  @override
  String get jobOn => 'Zapnuto';
  @override
  String jobUpdateFailed(Object? e) => 'Úlohu se nepodařilo změnit: $e';
  @override
  String get deleteJob => 'Smazat úlohu';
  @override
  String deleteJobTitle(String name) => 'Smazat úlohu $name?';
  @override
  String get deleteJobMessage =>
      'Úloha zmizí ze serveru a už se nespustí. Vrátit to nepůjde.';
  @override
  String get jobDeleted => 'Úloha je smazaná';
  @override
  String get jobCustomSchedule => 'Vlastní plán';
  @override
  String jobRelativeSchedule(String duration, bool repeats) =>
      repeats ? 'Interval: $duration' : 'Jednou za $duration';
  @override
  String get scheduleLabel => 'Plán';
  @override
  String get resultLabel => 'Výsledek';
  @override
  String chatWith(String hob) => 'Chat Hobíka $hob';
  @override
  String repeatProgress(int done, int times) => 'Proběhlo $done z $times';
  @override
  String get promptLabel => 'Zadání';
  @override
  String get lastErrorLabel => 'Poslední chyba';
  @override
  String get lastRunLabel => 'Poslední běh';
  @override
  String get showMore => 'Zobrazit vše';
  @override
  String get showLess => 'Zobrazit méně';
  @override
  String get runHistory => 'Historie běhů';
  @override
  String get noRuns => 'Úloha ještě neběžela.';
  @override
  String get runsLoadFailed => 'Historii se nepodařilo načíst.';
  @override
  String runDuration(String d) => 'trvalo $d';
  @override
  String toolCallCount(int n) => switch (n) {
    1 => '1 nástroj',
    >= 2 && <= 4 => '$n nástroje',
    _ => '$n nástrojů',
  };
  @override
  String get originalJobOutput => 'Původní výstup úlohy';
  @override
  String get scheduledRun => 'Naplánovaná úloha';
  @override
  String scheduledRunPrompt(String job) => 'Naplánovaná úloha: $job';
  @override
  String messageFromHob(String? sender) =>
      sender == null ? 'Zpráva od jiného Hobíka' : 'Zpráva od $sender';
  @override
  String replyTo(String? sender) =>
      sender == null ? 'Odpověď' : 'Odpověď pro $sender';
  @override
  String get withReply => 's odpovědí';
  @override
  String get delegationDone => 'Úloha na pozadí je hotová';
  @override
  String get delegationBatch => 'Skupina úloh skončila';
  @override
  String get delegationFailed => 'Dílčí úloha se nezdařila';
  @override
  String get processDone => 'Proces na pozadí skončil';

  // --- biometric lock ------------------------------------------------------
  @override
  String unlockWith(BiometricKind kind) => switch (kind) {
    BiometricKind.faceId => 'Odemknout přes Face ID',
    BiometricKind.touchId => 'Odemknout přes Touch ID',
    BiometricKind.fingerprint => 'Odemknout otiskem prstu',
    BiometricKind.face => 'Odemknout obličejem',
    BiometricKind.generic => 'Odemknout biometrií',
  };
  @override
  String signInWith(BiometricKind kind) => switch (kind) {
    BiometricKind.faceId => 'Přihlásit přes Face ID',
    BiometricKind.touchId => 'Přihlásit přes Touch ID',
    BiometricKind.fingerprint => 'Přihlásit otiskem prstu',
    BiometricKind.face => 'Přihlásit obličejem',
    BiometricKind.generic => 'Přihlásit biometrií',
  };
  @override
  String biometricSetting(BiometricKind kind) => switch (kind) {
    BiometricKind.faceId => 'Odemykat přes Face ID',
    BiometricKind.touchId => 'Odemykat přes Touch ID',
    BiometricKind.fingerprint => 'Odemykat otiskem prstu',
    BiometricKind.face => 'Odemykat obličejem',
    BiometricKind.generic => 'Odemykat biometrií',
  };
  @override
  String get biometricSettingHint =>
      'Při spuštění a po minutě mimo aplikaci. Přihlášení bez psaní hesla.';
  @override
  String get biometricReason => 'Ověř, že jsi to ty';
  @override
  String get locked => 'Zamčeno';
  @override
  String get signInWithPassword => 'Přihlásit se heslem';
  @override
  String get biometricFailed => 'Ověření se nepovedlo, zkus to znovu.';
  @override
  String get biometricUnavailable =>
      'Biometrie teď není k dispozici. Přihlas se heslem.';

  // --- settings ------------------------------------------------------------
  @override
  String get security => 'Zabezpečení';
  @override
  String get about => 'O aplikaci';
  @override
  String get appVersion => 'Verze';
  @override
  String get signedInAs => 'Přihlášen jako';
  @override
  String get licenses => 'Licence';
  @override
  String get licensesHint => 'Písmo Geist a knihovny s otevřeným kódem';
  @override
  String get technologies => 'Použité technologie';
  @override
  String get hermesAttribution =>
      'Hobíci běží na platformě Hermes Agent s otevřeným kódem od Nous Research. '
      'Platforma je dostupná pod licencí MIT.';
  @override
  String get hermesProjectLink => 'Projekt Hermes Agent';
  @override
  String get hermesLicenseLink => 'Licence MIT';
  @override
  String get language => 'Jazyk';
  @override
  String get languageSystem => 'Podle zařízení';
  @override
  String languageSystemNow(String name) => 'Teď: $name';
  @override
  String get languageName => 'Čeština';
  @override
  String get appearanceSystem => 'Podle systému';
  @override
  String get appearanceLight => 'Světlý';
  @override
  String get appearanceDark => 'Tmavý';

  // --- notifications -------------------------------------------------------
  @override
  String get notifications => 'Oznámení';
  @override
  String get notificationPrivacy => 'Obsah oznámení';
  @override
  String get privacyPrivate => 'Soukromá';
  @override
  String get privacyStandard => 'Standardní';
  @override
  String get privacyDetailed => 'Podrobná';
  @override
  String get detailedSummary => 'Jméno Hobíka a náhled zprávy';
  @override
  String get privateHint => 'Bez jména a textu zprávy';
  @override
  String get standardHint => 'Jméno Hobíka a důvod upozornění';
  @override
  String get detailedHint =>
      'Náhled posíláme přes služby pro doručování oznámení. Může se zobrazit i na zamčené obrazovce.';
  @override
  String get privacyPending =>
      'Změnu se nepodařilo potvrdit. Oznámení se můžou dál zobrazovat podle předchozího nastavení.';
  @override
  String get notifyPrivate => 'Máte nové upozornění.';
  @override
  String get notificationsSetting => 'Upozorňovat na Hobíky';
  @override
  String get notificationsHint => 'Odpovědi, otázky a žádosti o schválení.';
  @override
  String get notificationsBlocked =>
      'Povol oznámení pro HobCrew v nastavení zařízení.';
  @override
  String notifyApproval(String what) => 'Žádá o schválení: $what';
  @override
  String notifyClarify(String question) => 'Ptá se: $question';
  @override
  String get attentionTitle => 'Čeká na vás';

  @override
  String get attentionPending => 'K vyřízení';

  @override
  String get attentionReplies => 'Nové odpovědi';

  @override
  String get attentionApproval => 'Čeká na schválení';

  @override
  String get attentionQuestion => 'Doplňující otázka';

  @override
  String get attentionEmpty => 'Žádný Hob teď nečeká na vaše rozhodnutí.';

  @override
  String get attentionNoReplies => 'Zatím žádná nová odpověď.';

  @override
  String get attentionOffline =>
      'Čekající požadavky uvidíte po připojení k serveru.';

  @override
  String get notifyApprovalNeeded => 'Hobík čeká na tvé schválení.';
  @override
  String get notifyQuestion => 'Hobík má doplňující otázku.';
  @override
  String get notifyReplyDone => 'Hobík poslal odpověď.';
  @override
  String get notifyScheduled => 'Výsledek naplánované úlohy je připravený.';
  @override
  String get notifyGroupMessage => 'Ve skupině je nová zpráva.';
  @override
  String get notifyGroupApproval => 'Ve skupině čeká žádost o schválení.';
  @override
  String get notifyGroupFailed =>
      'Odpověď se nepovedla. Zkusit znovu, nebo zahodit?';
  @override
  String get notifyChannelName => 'Hobíci';
  @override
  String get notifyChannelDescription =>
      'Dokončené odpovědi a otázky od tvých Hobíků a ze skupinových chatů';

  // --- dates ---------------------------------------------------------------
  @override
  String get now => 'teď';
  @override
  String get today => 'dnes';
  @override
  String get tomorrow => 'zítra';
  @override
  String get yesterday => 'včera';
  @override
  String weekday(int day) => const [
    'pondělí',
    'úterý',
    'středa',
    'čtvrtek',
    'pátek',
    'sobota',
    'neděle',
  ][day - 1];
  @override
  String shortDate(DateTime t) => '${t.day}. ${t.month}.';

  // --- ready-made teams ----------------------------------------------------
  @override
  String get marketplaceLoadFailed => 'Hobíky se nepodařilo načíst.';
  @override
  String get marketplaceTaskHeading => 'S čím ti má Hobík pomoct?';
  @override
  String get marketplaceTrySample => 'Zobrazit vzorové zadání';
  @override
  String get marketplaceHideSample => 'Skrýt vzorové zadání';
  @override
  String get marketplaceSampleOutput => 'Ukázka výsledku';
  @override
  String get marketplaceAddHob => 'Přidat Hobíka';
  @override
  String get marketplaceOpenChat => 'Otevřít chat';
  @override
  String get marketplaceAccessNote =>
      'K odpovědi potřebuje Hobík připojenou AI.';
  @override
  String get marketplaceAddFailed =>
      'Hobíka se nepodařilo přidat. Zkus to znovu za chvíli.';
  @override
  String get marketplaceInsertSample => 'Vložit vzorový text';
  @override
  String get teamsSection => 'Týmy';
  @override
  String get teamsTitle => 'Marketplace';
  @override
  String get teamsIntro =>
      'Celý tým Hobíků na jedno klepnutí: každý má svou roli a pokyny, '
      'všichni jsou v jedné složce a spolu ve skupinovém chatu.';
  @override
  String get marketplaceHobsEmpty => 'V katalogu zatím nejsou žádní Hobíci.';
  @override
  String get marketplaceCreateCustomHob => 'Vytvořit vlastního Hobíka';
  @override
  String get teamsEmpty => 'V katalogu zatím nejsou žádné týmy.';
  @override
  String get marketplaceBrowseHobs => 'Prohlédnout Hobíky';
  @override
  String teamsLoadFailed(String reason) =>
      'Katalog týmů se nepodařilo načíst: $reason';
  @override
  String teamMemberCount(int n) => switch (n) {
    1 => '1 Hobík',
    >= 2 && <= 4 => '$n Hobíci',
    _ => '$n Hobíků',
  };
  @override
  String get addTeam => 'Přidat tým';
  @override
  String teamFolder(String name) => 'Hobíky najdeš ve složce $name';
  @override
  String get teamMembersHeading => 'Kdo v týmu bude';
  @override
  String get teamInstructions => 'Pokyny (SOUL.md)';
  @override
  String get teamJobsHeading => 'Naplánované úlohy';
  @override
  String get teamJobsOff =>
      'Úlohy se založí vypnuté. Zapneš je v profilu Hobíka.';
  @override
  String teamModel(String model) => 'Model $model';
  @override
  String teamHandleTaken(String wanted) =>
      '@$wanted už existuje, proto dostane jiný identifikátor.';
  @override
  String get teamImporting => 'Zakládám tým…';
  @override
  String get teamStepLookRefused =>
      'Vzhled a složku se nepodařilo uložit. Uprav je v profilu Hobíka.';
  @override
  String get teamStepJobNotPaused =>
      'Úlohu se nepodařilo vypnout, poběží podle plánu.';
  @override
  String teamImportFailed(String reason) =>
      'Tým se nepodařilo dokončit: $reason';
  @override
  String get teamFinish => 'Dokončit';
  @override
  String get teamDeleteCreated => 'Smazat založené';
  @override
  String get teamDeletedCreated => 'Založení Hobíci jsou smazaní';
  @override
  String teamReady(String name) => 'Tým $name je připravený';
  @override
  String get teamLeave => 'Odejít';
  @override
  String get teamLeaveTitle =>
      'Tým není hotový. Založení Hobíci zůstanou na serveru.';
}
