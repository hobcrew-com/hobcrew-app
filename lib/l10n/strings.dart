import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../state/biometrics.dart';

import 'strings_cs.dart';
import 'strings_en.dart';

/// Every user-facing text of the app. One subclass per language pack:
/// [StringsCs] and [StringsEn].
///
/// Widgets read the pack with [Strings.of] so they rebuild when the language
/// changes. Code without a [BuildContext] (state, formatting) reads
/// [Strings.current].
abstract class Strings {
  const Strings();

  /// The active pack. Kept in sync by [delegate] and by the language setting.
  static Strings current = const StringsCs();

  static Strings of(BuildContext context) =>
      Localizations.of<Strings>(context, Strings) ?? current;

  static const supportedLocales = [Locale('cs'), Locale('en')];

  static const LocalizationsDelegate<Strings> delegate = _StringsDelegate();

  static Strings forLocale(Locale locale) =>
      locale.languageCode == 'cs' ? const StringsCs() : const StringsEn();

  /// Picks the app language for the device's preferred languages: the first
  /// one we have a pack for wins. Slovak readers get Czech; everyone else
  /// without a pack gets English.
  static Locale resolve(List<Locale>? preferred) {
    for (final l in preferred ?? const <Locale>[]) {
      switch (l.languageCode) {
        case 'cs' || 'sk':
          return const Locale('cs');
        case 'en':
          return const Locale('en');
      }
    }
    return const Locale('en');
  }

  /// Language code of this pack ("cs", "en").
  String get code;

  // --- login ---------------------------------------------------------------
  String get loginSubtitle;
  String get welcomeTitle;
  String get welcomeWhat;
  String get welcomeTalk;
  String get welcomeSafe;
  String get welcomeStart;
  String get serverLabel;
  String get serverInvalid;
  String get serverRequiresHttps;
  String get usernameLabel;
  String get passwordLabel;
  String get showPassword;
  String get hidePassword;
  String get fieldRequired;
  String get rememberPassword;
  String get signIn;
  String get savedPasswordExpired;

  // --- errors --------------------------------------------------------------
  String get errorBadCredentials;
  String get errorNoPasswordLogin;
  String get errorTooManyAttempts;
  String get errorServerDown;
  String errorServer(String message);
  String errorUnreachable(String message);
  String errorTls(String message);
  String get errorTimeout;
  String get errorNotConnected;
  String get errorConnectionClosed;
  String get errorBadServerUrl;
  String get errorNoSessionCookie;

  // --- hob list ------------------------------------------------------------
  String get hobsTitle;
  String get discover;
  String get pickHob;
  String get account;
  String get settings;
  String get markAllRead;
  String get signOut;
  String get accounts;
  String get addServer;
  String get manageAccounts;
  String signOutFrom(String name);
  String get accountName;
  String get accountNameHint;
  String get accountColor;
  String accountColorName(int i);
  String get signInAndSwitch;
  String get addServerHint;

  /// Demo mode: the button on the login screen and the name of the demo
  /// account.
  String get tryDemo;
  String get demoAccountName;

  /// Pairing: the login screen's choice between scanning a server's QR code
  /// and typing the details, the way back to that choice, and the scanner.
  String get scanQr;
  String get enterManually;
  String get back;
  String get mobilePairingTitle;
  String get signInInterrupted;
  String get mobilePairingUnavailable;
  String get mobilePairingSignInFailed;
  String get desktopPairingStart;
  String get desktopPairingTitle;
  String get desktopPairingPasteTitle;
  String get desktopPairingInstructions;
  String get desktopPairingCopyCode;
  String get desktopPairingCopyFailed;
  String get desktopPairingVerificationCode;
  String get desktopPairingCompare;
  String get desktopPairingCheck;
  String get desktopPairingPending;
  String get desktopPairingCheckFailed;
  String get scanTitle;
  String get scanInstruction;
  String get scanNotPairing;
  String get scanNewerVersion;
  String get scanNoPermission;
  String get scanNoCamera;
  String get scanTorchOn;
  String get scanTorchOff;
  String get otherServer;
  String get savedAccounts;
  String switchedTo(String name);
  String get editAccount;
  String get newPassword;
  String get newPasswordHint;
  String get accountSaved;
  String get removeAccount;
  String removeAccountTitle(String name);
  String get removeAccountBody;
  String get remove;
  String get accountActive;
  String get accountsHint;
  String get dragToReorder;
  String get searchEverything;
  String get searchMessages;
  String get inMessages;
  String get findingMessages;
  String get nothingFound;
  String get searchHint;
  String get searchMissing;
  String get searchOlderMessages;
  String get searchLoadFailed;
  String get searchChat;
  String get searchUnavailable;
  String searchOneFailed(String name);
  String get searchHobs;
  String get clearSearch;
  String get searchModels;
  String get noModelMatches;
  String get retry;
  String get noHobs;
  String get noHobsTitle;
  String get hobsLoadFailed;
  String get pickHobHint;
  String get noMatches;
  String get working;
  String get noMessagesYet;
  String get connected;
  String get connecting;
  String get disconnected;
  String get folderFallback;
  String get unassigned;
  String get renameFolder;
  String get renameFolderTitle;
  String get folderNameLabel;
  String get save;
  String get cancel;
  String get renameFolderFailed;
  String get folderOptions;
  String get moveFolder;

  // --- hob menu (long-press / right-click on a row) ------------------------
  String hobMenuLabel(String hob);
  String get pinHob;
  String get unpinHob;
  String get hideHob;
  String get unhideHob;
  String get moveToFolder;
  String get removeFromFolder;
  String get newFolder;
  String get newFolderTitle;
  String get hiddenHobs;
  String hobHidden(String hob);
  String get undo;
  String get hobChangeFailed;
  String get deleteHob;
  String deleteHobTitle(String hob);
  String get deleteHobMessage;
  String hobDeleted(String hob);
  String hobDeleteFailed(String reason);

  /// Duplicating a Hob and the group chats it sits in, from its menu.
  String get duplicateHob;
  String hobCopyTitle(String hob);
  String hobDuplicating(String hob);
  String hobDuplicated(String copy);
  String hobDuplicateFailed(String reason);
  String get hobDuplicateNoName;
  String get hobGroupsMenu;
  String hobGroupsTitle(String hob);
  String get hobNoGroups;
  String newGroupWith(String hob);
  String get hobGroupsHint;

  // --- hob profile ---------------------------------------------------------
  String get hobProfile;
  String editHob(String hob);
  String get appearance;
  String get blobFaceLabel;
  String get randomizeFace;
  String get shapeLabel;
  String get colorLabel;
  String get byName;
  String get autoLabel;
  String get hobTitleLabel;
  String get hobDescriptionLabel;
  String get hobDescriptionHint;
  String get modelSection;
  String get providerLabel;
  String get modelLabel;
  String get chooseModel;
  String get inheritModel;
  String get modelRequired;
  String get soulSection;
  String get profileSection;
  String get editSoul;
  String get soulEmpty;
  String get done;
  String get soulHint;
  String get setupLoadFailed;
  String get confirmModelTitle;
  String get confirmModelFallback;
  String get switchModel;
  String hobSaved(String hob);
  String hobSaveFailed(String reason);
  String get hobSaveRefused;
  String get discardChangesTitle;
  String get discardChanges;
  String get keepEditing;

  // --- new hob -------------------------------------------------------------
  String get newHob;
  String get addHobTitle;
  String get customHob;
  String get createCustomHob;
  String get newHobNameLabel;
  String get newHobNameHint;
  String get hobHandleLabel;
  String get editHobHandle;
  String get hobHandleHelp;
  String get hobHandleInvalid;
  String get hobHandleTaken;
  String hobCreated(String hob);
  String hobCreateFailed(String reason);

  // --- chat ----------------------------------------------------------------
  String get scheduledJobs;
  String get connectionLost;
  String get reconnectNow;
  String get loadingMessages;

  // --- offline -------------------------------------------------------------
  String get offlineTitle;
  String get offlineShort;
  String get noSavedMessages;

  /// How to get back online: Wi-Fi or mobile data on a phone, a network on
  /// a desktop.
  String offlineHint({required bool phone});
  String get offlineRetry;
  String get offlineChecking;
  String newMessages(int n);
  String get jumpToEnd;
  String get tryAgain;

  String get openingChat;
  String get loadingNewMessages;
  String workingOn(String? status);
  String get workingInBackground;
  String activeAgo(String age);

  /// "active 3 h ago" in words, for a chat header.
  String activeSince(DateTime t, {DateTime? now});
  String get chatMenu;
  String get a11yPinned;
  String get a11yUnread;
  String a11yUnreadMessages(int count);
  String messageFrom(String who);
  String get toolsUsed;
  String get timeline;
  String get timelineSubtitle;
  String get timelineEmpty;
  String get timelineEmptyHint;
  String get timelineBack;
  String get timelineFailed;
  String get timelineMissing;
  String get timelineUnavailable;
  String get timelineRefresh;
  String get timelineMore;
  String get searchInChat;
  String get searchNone;
  String searchCount(int at, int of);
  String get searchOlder;
  String get searchNewer;
  String get linkLabel;
  String get fileLabel;
  String get resizeList;
  String writeTo(String hob);
  String get interruptedTag;
  String get voiceCallStart;
  String get voiceCallEnd;
  String get voiceCallListening;
  String get voiceCallAutoSend;
  String get voiceCallAwaitingInput;
  String get voiceCallDialing;
  String get voiceCallWaiting;
  String get voiceCallSpeaking;
  String get voiceCallMicOff;
  String get voiceCallSpeakToInterrupt;
  String get voiceCallPaused;
  String get voiceCallMute;
  String get voiceCallHangUp;
  String get voiceCallEnableMicrophone;
  String get voiceCallNotReady;
  String get voiceCallNeedsVoice;
  String get voiceCallOutputMuted;
  String get voiceCallOutputUnavailable;
  String get voiceCallPrepareFailed;
  String get voiceCallUnavailable;

  String get voicePreparing;
  String get voiceFinishing;
  String get voiceMicrophone;
  String get voiceDictationUnavailable;
  String get voiceNoWords;
  String get voiceReadMessage;
  String get voiceStopReading;
  String get hobSpeechSettings;
  String get hobSpeechLanguage;
  String get hobSpeechVoice;
  String get hobSpeechAppLanguage;
  String get hobSpeechDefaultVoice;
  String get hobSpeechPreview;
  String get hobSpeechSample;
  String get hobSpeechLoading;
  String get hobSpeechLoadFailed;
  String get hobSpeechSaveFailed;
  String get hobSpeechMissingVoice;
  String get hobSpeechMissingLanguage;
  String hobSpeechVoiceNumber(int number);
  String get voiceReadingUnavailable;

  String get copy;
  String get copied;
  String get thinking;
  String get insertPrompt;
  String get messageHint;
  String get stop;
  String get send;
  String get queueSend;
  String get queueSendFull;
  String get queueSendHint;
  String get sendOptions;
  String get queuedMessage;
  String get queueUnconfirmed;
  String get steerReply;
  String get steerReplyHint;
  String get steerUnavailable;
  String get steerUnconfirmed;
  String steerAccepted(String text);

  // Attachments and sharing
  String get addAttachment;
  String get takePhoto;
  String get choosePhotos;
  String get chooseFiles;
  String get addLink;
  String get pasteImage;
  String get noImageInClipboard;
  String get linkHint;
  String get linkInvalid;
  String get add;
  String get removeAttachment;
  String uploadFailed(Object error);
  String get uploadNoPath;
  String get groupAttachmentUploadFailed;
  String get groupAttachmentsUnavailable;
  String get groupAttachmentLimits;
  String get groupAttachmentDownloadFailed;
  String attachmentTooLarge(int mb);
  String pickFailed(Object error);
  String get waitForUploads;
  String get linkOpenFailed;
  String loadRemoteImageFrom(String source);
  String get remoteImageLoadFailed;
  String get shareTitle;
  String shareSummary(int count);
  String get shareNoHobs;
  String get modelTooltip;
  String get sessionModelTitle;
  String get sessionModelHint;
  String get hobDefaultTag;
  String get useHobDefaultModel;
  String get sessionModelTag;
  String modelSwitchDeferred(String model);
  String get modelsUnavailable;
  String get reasoningLevel;
  String get chatSettings;
  String get approvalHeading;
  String get approvalScope;
  String get reasoning;
  String get approvalModeTooltip;
  String approvalModeLabel(String mode);
  String approvalModeHint(String mode);
  String approvalTitle(String? tool);

  /// Display only. The server identifies an answer by its original text.
  String questionChoice(String choice) => choice;
  String approvalRisk(String description) => description;

  String get approvalFullCommand;
  String get approvalShowFullCommand;
  String get approvalCommandHiddenCharacters;
  String get allowOnce;
  String get allowSession;
  String get allowAlways;
  String get deny;
  String get hobAsks;
  String get quoteMessage;
  String get removeQuote;
  String get showQuoted;
  String get quoteUnavailable;
  String get restoredQuestion;
  String timeLeft(String time);
  String get promptExpired;
  String get promptResolved;
  String get approvalWaiting;
  String get clarifyWaiting;
  String get orOwnAnswer;
  String get answerHint;
  String get skip;
  String get answer;

  /// Short label of a tool family in the activity line, or null to show the
  /// tool's own name.
  String? toolLabel(String tool);

  // --- chat state ----------------------------------------------------------
  String openChatFailed(Object e);
  String recoverFailed(Object e);
  String get chatNotReady;
  String interruptFailed(Object e);
  String reasoningChangeFailed(Object e);
  String modelChangeFailed(Object e);
  String approvalModeChangeFailed(Object e);
  String approvalAnswerFailed(Object e);
  String clarifyAnswerFailed(Object e);
  String preparingTool(String? tool);
  String get unknownError;
  String get interruptedNotice;
  String get replyFailed;

  // --- group chats ---------------------------------------------------------
  String get groupChats;
  String get newGroupChat;
  String get groupPickTitle;
  String get groupPickHint;
  String get groupNameLabel;
  String groupPickCount(int picked, int max);
  String get create;
  String get groupCreateFailed;
  String groupLoadFailed(String reason);
  String get groupSendUnconfirmed;
  String get groupDisbandUnconfirmed;
  String groupMembers(int n);
  String get groupMessageHint;
  String get groupEmpty;
  String get groupOptions;
  String get groupAddMember;
  String get groupAddMemberUnavailable;
  String get groupAddMemberUnconfirmed;
  String get groupAddMemberFailed;
  String get groupAddMemberEmpty;
  String groupAddMemberTitle(String name);
  String get groupAddMemberHistory;
  String groupMemberAdded(String name);
  String get newGroupFromChat;
  String get newGroupFromChatHint;
  String get renameGroup;
  String get renameGroupTitle;
  String get disbandGroup;
  String get disbandGroupBody;
  String get disband;
  String get groupDisbanded;
  String get you;
  String mention(String handle);
  String memberStateLabel(String state);
  String get memberWaits;
  String get roundCapped;
  String get continueRound;
  String turnFailed(String member, String? reason);
  String get turnCancelled;
  String memberAsks(String member);
  String memberFailed(String member);
  String get discardTurn;
  String groupWorking(String members);

  // --- scheduled jobs ------------------------------------------------------
  String get refresh;
  String jobsLoadFailed(Object? e);
  String get noJobs;
  String nextRun(String when);
  String get paused;
  String lastRun(String when);
  String get failedTag;
  String get jobFallback;

  /// The job editor and a job's detail.
  String get newJob;
  String get jobName;
  String get jobNameHint;
  String get jobPrompt;
  String get jobPromptHint;
  String get whenToRun;
  String get freqOnce;
  String get freqHourly;
  String get freqDaily;
  String get freqWeekdays;
  String get freqWeekly;
  String get freqMonthly;
  String get freqInterval;
  String get freqAdvanced;
  String get atTime;
  String get onDay;
  String get dayOfMonth;
  String get inHowLong;
  String get everyHowOften;
  String get unitMinutes;
  String get unitHours;
  String get unitDays;

  /// Short weekday names, Monday first.
  List<String> get weekdaysShort;
  String get cronExpression;
  String get cronInvalid;
  String get numberInvalid;
  String get stopAfter;
  String get stopAfterHelper;
  String get deliverTo;
  String get deliverHistory;
  String deliverChat(String hob);
  String get continuity;
  String get continuityHelper;
  String get createJob;
  String jobCreated(String name);
  String get jobCreateFailed;
  String get runNow;
  String get runStarted;
  String get runningNow;
  String get stopRun;
  String get stopRunTitle;
  String stopRunMessage(String name);
  String get keepRunning;
  String runSince(String time);
  String get cronStopping;
  String get cronSent;
  String get cronWaiting;
  String get cronStopped;
  String get cronStoppedTag;
  String get cronFinished;
  String get cronFinishedTag;
  String get cronDelivered;
  String get cronQueued;
  String get cronDeliveryFailed;
  String get cronDeliveredInfo;
  String get cronQueuedInfo;
  String get cronDeliveryFailedInfo;
  String get cronRunAgainHint;
  String get cronCheckHint;
  String get cronGotIt;
  String get cronFailed;
  String get cronUnknown;
  String get cronCheck;
  String get cronUnsupported;
  String get cronChanged;
  String cronNext(String when);
  String get jobOn;
  String jobUpdateFailed(Object? e);
  String get deleteJob;
  String deleteJobTitle(String name);
  String get deleteJobMessage;
  String get jobDeleted;
  String get scheduleLabel;
  String get jobCustomSchedule;
  String jobRelativeSchedule(String duration, bool repeats);
  String get resultLabel;
  String chatWith(String hob);
  String repeatProgress(int done, int times);
  String get promptLabel;
  String get lastErrorLabel;
  String get lastRunLabel;
  String get showMore;
  String get showLess;
  String get runHistory;
  String get noRuns;
  String get runsLoadFailed;
  String runDuration(String d);
  String toolCallCount(int n);

  /// A scheduled job's output in a Hob's chat.
  String get originalJobOutput;
  String get scheduledRun;
  String scheduledRunPrompt(String job);

  /// Turns the gateway writes in the user's place: another Hob's message
  /// (with the Hob's folded answer) and finished background work.
  String messageFromHob(String? sender);
  String replyTo(String? sender);
  String get withReply;
  String get delegationDone;
  String get delegationBatch;
  String get delegationFailed;
  String get processDone;

  // --- biometric lock ------------------------------------------------------
  /// Lock screen button, e.g. "Unlock with Face ID".
  String unlockWith(BiometricKind kind);

  /// Login screen button, e.g. "Sign in with Face ID".
  String signInWith(BiometricKind kind);

  /// Settings switch, e.g. "Unlock with Face ID".
  String biometricSetting(BiometricKind kind);
  String get biometricSettingHint;

  /// Shown by the system prompt itself.
  String get biometricReason;
  String get locked;
  String get signInWithPassword;
  String get biometricFailed;
  String get biometricUnavailable;

  // --- settings ------------------------------------------------------------
  String get security;
  String get about;
  String get appVersion;
  String get signedInAs;
  String get licenses;
  String get licensesHint;

  String get technologies;
  String get hermesAttribution;
  String get hermesProjectLink;
  String get hermesLicenseLink;
  String get language;
  String get languageSystem;
  String languageSystemNow(String name);

  /// This pack's language, written in that language.
  String get languageName;

  String get appearanceSystem;
  String get appearanceLight;
  String get appearanceDark;

  // --- notifications -------------------------------------------------------
  String get notifications;

  /// Settings switch.
  String get notificationPrivacy;
  String get privacyPrivate;
  String get privacyStandard;
  String get privacyDetailed;
  String get privateHint;
  String get detailedSummary;
  String get standardHint;
  String get detailedHint;
  String get privacyPending;
  String get notifyPrivate;
  String get notificationsSetting;
  String get notificationsHint;

  /// The system refuses them (permission denied or turned off for the app).
  String get notificationsBlocked;

  /// Body of the notification for a pending approval.
  String notifyApproval(String what);

  /// Body of the notification for a clarify question.
  String notifyClarify(String question);

  String get attentionTitle;
  String get attentionPending;
  String get attentionReplies;
  String get attentionApproval;
  String get attentionQuestion;
  String get attentionEmpty;
  String get attentionNoReplies;
  String get attentionOffline;
  String get notifyApprovalNeeded;
  String get notifyQuestion;
  String get notifyReplyDone;
  String get notifyScheduled;
  String get notifyGroupMessage;
  String get notifyGroupApproval;

  /// Body of a group chat's notification for a member turn that failed and
  /// waits for the user to retry or drop it.
  String get notifyGroupFailed;

  /// Android notification channel shown in the system settings.
  String get notifyChannelName;
  String get notifyChannelDescription;

  // --- dates ---------------------------------------------------------------
  String get now;
  String get today;
  String get tomorrow;
  String get yesterday;

  /// Day name, 1 = Monday … 7 = Sunday, as in [DateTime.weekday].
  String weekday(int day);
  String shortDate(DateTime t);

  // --- ready-made teams ----------------------------------------------------
  String get marketplaceLoadFailed;
  String get marketplaceTaskHeading;
  String get marketplaceTrySample;
  String get marketplaceHideSample;
  String get marketplaceSampleOutput;
  String get marketplaceAddHob;
  String get marketplaceOpenChat;
  String get marketplaceAccessNote;
  String get marketplaceAddFailed;
  String get marketplaceInsertSample;
  String get teamsSection;
  String get teamsTitle;
  String get teamsIntro;
  String get marketplaceHobsEmpty;
  String get marketplaceCreateCustomHob;
  String get teamsEmpty;
  String get marketplaceBrowseHobs;
  String teamsLoadFailed(String reason);
  String teamMemberCount(int n);
  String get addTeam;
  String teamFolder(String name);
  String get teamMembersHeading;
  String get teamInstructions;
  String get teamJobsHeading;
  String get teamJobsOff;
  String teamModel(String model);
  String teamHandleTaken(String wanted);
  String get teamImporting;
  String get teamStepLookRefused;
  String get teamStepJobNotPaused;
  String teamImportFailed(String reason);
  String get teamFinish;
  String get teamDeleteCreated;
  String get teamDeletedCreated;
  String teamReady(String name);
  String get teamLeave;
  String get teamLeaveTitle;
}

class _StringsDelegate extends LocalizationsDelegate<Strings> {
  const _StringsDelegate();

  @override
  bool isSupported(Locale locale) => Strings.supportedLocales.any(
    (l) => l.languageCode == locale.languageCode,
  );

  @override
  Future<Strings> load(Locale locale) {
    final strings = Strings.forLocale(locale);
    Strings.current = strings;
    return SynchronousFuture(strings);
  }

  @override
  bool shouldReload(_StringsDelegate old) => false;
}
