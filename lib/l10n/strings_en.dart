import '../state/biometrics.dart';
import 'strings.dart';

/// English language pack. Same voice as the Czech one: short, plain, casual.
class StringsEn extends Strings {
  const StringsEn();

  @override
  String get code => 'en';

  // --- login ---------------------------------------------------------------
  @override
  String get loginSubtitle => 'Connect to your crew';
  @override
  String get welcomeTitle => 'Welcome to the Hobs';
  @override
  String get welcomeWhat =>
      'Each Hob is one agent on your server, with its own job and memory.';
  @override
  String get welcomeTalk =>
      'Write to it like in a chat. It answers and can reach for tools.';
  @override
  String get welcomeSafe =>
      'Before it runs anything risky, it asks for your approval.';
  @override
  String get welcomeStart => 'Get started';
  @override
  String get serverLabel => 'Server address';
  @override
  String get serverInvalid =>
      'Enter a server address, such as https://crew.example.com';
  @override
  String get serverRequiresHttps =>
      'Use a secure server address starting with https://.';
  @override
  String get usernameLabel => 'Username';
  @override
  String get passwordLabel => 'Password';
  @override
  String get showPassword => 'Show password';
  @override
  String get hidePassword => 'Hide password';
  @override
  String get fieldRequired => 'Required';
  @override
  String get rememberPassword => 'Remember password';
  @override
  String get signIn => 'Sign in';
  @override
  String get savedPasswordExpired =>
      'Your saved password no longer works. Sign in again.';

  // --- errors --------------------------------------------------------------
  @override
  String get errorBadCredentials => 'Wrong username or password.';
  @override
  String get errorNoPasswordLogin =>
      'This server doesn\'t allow password sign-in (provider "basic").';
  @override
  String get errorTooManyAttempts => 'Too many attempts. Wait a moment.';
  @override
  String get errorServerDown => 'The server is unavailable (503).';
  @override
  String errorServer(String message) => 'Server error: $message';
  @override
  String errorUnreachable(String message) =>
      'Can\'t reach the server: $message';
  @override
  String errorTls(String message) => 'TLS error: $message';
  @override
  String get errorTimeout => 'The request timed out.';
  @override
  String get errorNotConnected => 'The app is not connected to the server.';
  @override
  String get errorConnectionClosed => 'The connection to the server dropped.';
  @override
  String get errorBadServerUrl => 'That server address isn\'t valid.';
  @override
  String get errorNoSessionCookie =>
      'The server didn\'t return a session cookie';

  // --- hob list ------------------------------------------------------------
  @override
  String get hobsTitle => 'Hobs';

  @override
  String get discover => 'Discover';
  @override
  String get pickHob => 'Pick a Hob on the left';
  @override
  String get account => 'Account';
  @override
  String get settings => 'Settings';
  @override
  String get markAllRead => 'Mark all as read';
  @override
  String get signOut => 'Sign out';
  @override
  String get accounts => 'Accounts';
  @override
  String get addServer => 'Add server';
  @override
  String get manageAccounts => 'Manage accounts';
  @override
  String signOutFrom(String name) => 'Sign out of $name';
  @override
  String get accountName => 'Account name';
  @override
  String get accountNameHint => 'e.g. Home, Work';
  @override
  String get accountColor => 'Color';
  @override
  String accountColorName(int i) =>
      const ['green', 'purple', 'orange', 'blue', 'pink', 'amber'][i % 6];
  @override
  String get signInAndSwitch => 'Sign in and switch';
  @override
  String get addServerHint => 'The account is saved once signing in works.';
  @override
  String get tryDemo => 'Try the demo, no server needed';
  @override
  String get demoAccountName => 'Demo';
  @override
  String get scanQr => 'Scan the server\'s QR code';
  @override
  String get enterManually => 'Type the details';
  @override
  String get back => 'Back';
  @override
  String get mobilePairingTitle => 'Connect to this server?';
  @override
  String get signInInterrupted => 'Sign-in was interrupted. Try again.';
  @override
  String get mobilePairingUnavailable =>
      'Couldn’t connect the crew. Create a new code on the HobCrew website.';
  @override
  String get mobilePairingSignInFailed =>
      'The code worked, but the app couldn’t sign in to the crew.';
  @override
  String get desktopPairingStart => 'Pair via HobCrew';
  @override
  String get desktopPairingTitle => 'Pair this Mac';
  @override
  String get desktopPairingPasteTitle =>
      'Paste the pairing code on the website';
  @override
  String get desktopPairingInstructions =>
      'On hobcrew.com, open your crew and expand “Connect HobCrew on your Mac”. Paste the code below into “Pairing code from the app”.';
  @override
  String get desktopPairingCopyCode => 'Copy code and open website';
  @override
  String get desktopPairingCopyFailed =>
      'Couldn’t copy the code. Select the code and copy it manually.';
  @override
  String get desktopPairingVerificationCode => 'Verification code';
  @override
  String get desktopPairingCompare =>
      'Compare this code with the verification code on the website. If they match, select “Pair Mac” on the website, then “Finish pairing” here.';
  @override
  String get desktopPairingCheck => 'Finish pairing';
  @override
  String get desktopPairingPending =>
      'No approved request yet. Check again after you approve it on the website. '
      'If it expired, close this window and start again.';
  @override
  String get desktopPairingCheckFailed => 'Couldn’t check pairing. Try again.';
  @override
  String get scanTitle => 'Scan the QR code';
  @override
  String get scanInstruction =>
      'Point your camera at the sign-in QR code on your crew’s page. '
      'If you use your own server, scan its sign-in QR code.';
  @override
  String get scanNotPairing =>
      'This code can’t sign you in. '
      'Scan the sign-in QR code from your crew page or your own server.';
  @override
  String get scanNewerVersion =>
      'This code is for a newer version of the app. Update HobCrew.';
  @override
  String get scanNoPermission =>
      'The camera is not allowed. Allow it for HobCrew in the system settings, or type the sign-in details.';
  @override
  String get scanNoCamera =>
      'The camera cannot be used here. Type the sign-in details instead.';
  @override
  String get scanTorchOn => 'Turn the light on';
  @override
  String get scanTorchOff => 'Turn the light off';
  @override
  String get otherServer => 'Another server';
  @override
  String get savedAccounts => 'Saved accounts';
  @override
  String switchedTo(String name) => 'Switched to $name';
  @override
  String get editAccount => 'Edit account';
  @override
  String get newPassword => 'New password';
  @override
  String get newPasswordHint => 'Leave empty to keep the saved password.';
  @override
  String get accountSaved => 'Account saved';
  @override
  String get removeAccount => 'Remove account';
  @override
  String removeAccountTitle(String name) => 'Remove $name?';
  @override
  String get removeAccountBody =>
      'Its saved password and session leave this device. The Hobs on the server stay.';
  @override
  String get remove => 'Remove';
  @override
  String get accountActive => 'Active';
  @override
  String get accountsHint =>
      'Only the active account is connected and sends notifications.';
  @override
  String get dragToReorder => 'Drag to reorder';
  @override
  String get searchEverything => 'All';
  @override
  String get searchMessages => 'Messages';
  @override
  String get inMessages => 'In messages';
  @override
  String get findingMessages => 'Searching messages…';
  @override
  String get nothingFound => 'No results';
  @override
  String get searchHint => 'Try a shorter phrase or a different word.';
  @override
  String get searchMissing =>
      'This message is missing from the loaded history.';
  @override
  String get searchOlderMessages => 'Load older messages';
  @override
  String get searchLoadFailed => 'Could not load messages.';
  @override
  String get searchChat => 'Open chat';
  @override
  String get searchUnavailable => 'Some chats could not be searched.';
  @override
  String searchOneFailed(String name) =>
      'Could not search the chat with $name.';
  @override
  String get searchHobs => 'Search Hobs and messages';
  @override
  String get clearSearch => 'Clear search';
  @override
  String get searchModels => 'Search models';
  @override
  String get noModelMatches => 'No model matches the search.';
  @override
  String get retry => 'Try again';
  @override
  String get noHobs =>
      'Create the first one, name it and say what it should help with.';
  @override
  String get noHobsTitle => 'No Hobs here yet';
  @override
  String get hobsLoadFailed => 'Could not load the Hobs';
  @override
  String get pickHobHint => 'Create a new one with + above the list.';
  @override
  String get noMatches => 'No Hobs match this filter.';
  @override
  String get working => 'working';
  @override
  String get noMessagesYet => 'No messages yet';
  @override
  String get connected => 'Connected';
  @override
  String get connecting => 'Connecting…';
  @override
  String get disconnected => 'Disconnected';
  @override
  String get folderFallback => 'Folder';
  @override
  String get unassigned => 'Unsorted';
  @override
  String get renameFolder => 'Rename';
  @override
  String get renameFolderTitle => 'Rename folder';
  @override
  String get folderNameLabel => 'Folder name';
  @override
  String get save => 'Save';
  @override
  String get cancel => 'Cancel';
  @override
  String get renameFolderFailed => 'Could not rename the folder. Try again.';
  @override
  String get folderOptions => 'Folder options';
  @override
  String get moveFolder => 'Move folder';

  // --- hob menu ------------------------------------------------------------
  @override
  String hobMenuLabel(String hob) => 'Options: $hob';
  @override
  String get pinHob => 'Pin';
  @override
  String get unpinHob => 'Unpin';
  @override
  String get hideHob => 'Hide';
  @override
  String get unhideHob => 'Show in the list';
  @override
  String get moveToFolder => 'Move to folder';
  @override
  String get removeFromFolder => 'Remove from folder';
  @override
  String get newFolder => 'New folder…';
  @override
  String get newFolderTitle => 'New folder';
  @override
  String get hiddenHobs => 'Hidden Hobs';
  @override
  String hobHidden(String hob) => '$hob is hidden';
  @override
  String get undo => 'Undo';
  @override
  String get hobChangeFailed => 'Could not save the change. Try again.';
  @override
  String get deleteHob => 'Delete';
  @override
  String deleteHobTitle(String hob) => 'Delete $hob?';
  @override
  String get deleteHobMessage =>
      'Its profile leaves the server with its settings, memory, skills and conversations. This cannot be undone.';
  @override
  String hobDeleted(String hob) => '$hob was deleted';
  @override
  String get duplicateHob => 'Duplicate';
  @override
  String hobCopyTitle(String hob) => '$hob (copy)';
  @override
  String hobDuplicating(String hob) => 'Copying $hob…';
  @override
  String hobDuplicated(String copy) => '$copy was created';
  @override
  String hobDuplicateFailed(String reason) => 'Could not copy the Hob: $reason';
  @override
  String get hobDuplicateNoName => 'There is no free name for the copy.';
  @override
  String get hobGroupsMenu => 'Group chats…';
  @override
  String hobGroupsTitle(String hob) => '$hob\'s group chats';
  @override
  String get hobNoGroups => 'This Hob is not in any group chat yet.';
  @override
  String newGroupWith(String hob) => 'New group with $hob';
  @override
  String get hobGroupsHint =>
      'The server does not let a group change its members. Start a new '
      'group for a different line-up.';
  @override
  String hobDeleteFailed(String reason) => 'Could not delete the Hob: $reason';

  // --- hob profile ---------------------------------------------------------
  @override
  String get hobProfile => 'Hob profile';
  @override
  String editHob(String hob) => 'Edit profile: $hob';
  @override
  String get appearance => 'Appearance';
  @override
  String get blobFaceLabel => 'Face';
  @override
  String get randomizeFace => 'Another face';
  @override
  String get shapeLabel => 'Classic shape';
  @override
  String get colorLabel => 'Color';
  @override
  String get byName => 'From the name';
  @override
  String get autoLabel => 'Auto';
  @override
  String get hobTitleLabel => 'Title';
  @override
  String get hobDescriptionLabel => 'Description';
  @override
  String get hobDescriptionHint => 'What should this Hob help with?';
  @override
  String get modelSection => 'Model';
  @override
  String get providerLabel => 'Provider';
  @override
  String get modelLabel => 'Model';

  @override
  String get chooseModel => 'Choose a model';
  @override
  String get inheritModel => 'Inherit from the default profile';
  @override
  String get modelRequired => 'Fill in both the provider and the model.';
  @override
  String get soulSection => 'SOUL.md';
  @override
  String get profileSection => 'Name and description';
  @override
  String get editSoul => 'Edit';
  @override
  String get soulEmpty =>
      'Empty so far. Write who the Hob is and how it should work.';
  @override
  String get done => 'Done';
  @override
  String get soulHint => 'The Hob\'s persona and standing instructions';
  @override
  String get setupLoadFailed =>
      'Could not load the model and SOUL.md. The rest of the profile can be edited.';
  @override
  String get confirmModelTitle => 'Switch the model?';
  @override
  String get confirmModelFallback =>
      'The server asks you to confirm the model change.';
  @override
  String get switchModel => 'Switch';
  @override
  String hobSaved(String hob) => '$hob profile saved';
  @override
  String hobSaveFailed(String reason) => 'Could not save: $reason';
  @override
  String get hobSaveRefused => 'The server refused the change. Try again.';
  @override
  String get discardChangesTitle => 'Discard unsaved changes?';
  @override
  String get discardChanges => 'Discard';
  @override
  String get keepEditing => 'Keep editing';

  // --- new hob -------------------------------------------------------------
  @override
  String get newHob => 'New Hob';
  @override
  String get addHobTitle => 'Add a Hob';
  @override
  String get customHob => 'Custom Hob';
  @override
  String get createCustomHob => 'Create Hob';
  @override
  String get newHobNameLabel => 'Name';
  @override
  String get newHobNameHint => 'For example Bookkeeper Pete';
  @override
  String get hobHandleLabel => 'Handle';
  @override
  String get editHobHandle => 'Edit handle';
  @override
  String get hobHandleHelp =>
      'Used for @mentions and as the profile name on the server. It cannot be changed later.';
  @override
  String get hobHandleInvalid =>
      'Only lowercase letters, numbers, - and _, starting with a letter or number.';
  @override
  String get hobHandleTaken => 'Another Hob already has this handle.';
  @override
  String hobCreated(String hob) => '$hob is ready';
  @override
  String hobCreateFailed(String reason) => 'Could not create the Hob: $reason';

  // --- chat ----------------------------------------------------------------
  @override
  String get scheduledJobs => 'Scheduled jobs';
  @override
  String get connectionLost =>
      'Lost the connection to the server. Reconnecting…';
  @override
  String get reconnectNow => 'Now';
  @override
  String get loadingMessages => 'Loading messages';

  // --- offline -------------------------------------------------------------
  @override
  String get offlineTitle => 'You are offline';
  @override
  String get offlineShort => 'Offline';
  @override
  String get noSavedMessages =>
      'This device has no saved messages from this chat.';
  @override
  String offlineHint({required bool phone}) => phone
      ? 'Turn on Wi-Fi or mobile data.'
      : 'Connect to Wi-Fi or a network.';
  @override
  String get offlineRetry => 'Try again';
  @override
  String get offlineChecking => 'Checking…';
  @override
  String newMessages(int n) => '$n new';
  @override
  String get jumpToEnd => 'Jump to latest';
  @override
  String get tryAgain => 'Retry';
  @override
  String get openingChat => 'Opening Hob Chat…';
  @override
  String get loadingNewMessages => 'Loading new messages…';
  @override
  String workingOn(String? status) =>
      status != null ? 'working · $status' : 'working…';
  @override
  String get workingInBackground => 'working in the background';
  @override
  String activeAgo(String age) => 'active $age';
  @override
  String activeSince(DateTime t, {DateTime? now}) {
    final d = (now ?? DateTime.now()).difference(t);
    if (d.inMinutes < 1) return 'active just now';
    if (d.inHours < 1) return 'active ${d.inMinutes} min ago';
    if (d.inDays < 1) return 'active ${d.inHours} h ago';
    if (d.inDays == 1) return 'active yesterday';
    if (d.inDays < 7) return 'active ${d.inDays} days ago';
    return 'last active ${shortDate(t)}';
  }

  @override
  String get chatMenu => 'More options';
  @override
  String get a11yPinned => 'pinned';
  @override
  String get a11yUnread => 'unread';
  @override
  String a11yUnreadMessages(int count) => switch (count) {
    > 99 => 'more than 99 unread messages',
    1 => '1 unread message',
    _ => '$count unread messages',
  };
  @override
  String messageFrom(String who) => '$who:';
  @override
  String get toolsUsed => 'Tools used';
  @override
  String get timeline => 'Timeline';
  @override
  String get timelineSubtitle => 'Your messages in this chat';
  @override
  String get timelineEmpty => 'No messages yet';
  @override
  String get timelineEmptyHint =>
      'Your messages will appear here, grouped by day.';
  @override
  String get timelineBack => 'Back to chat';
  @override
  String get timelineFailed => 'Could not load the timeline.';
  @override
  String get timelineMissing =>
      'Could not open this message. Refresh the list and try again.';
  @override
  String get timelineUnavailable => 'Timeline is unavailable on this server.';
  @override
  String get timelineRefresh => 'Refresh list';
  @override
  String get timelineMore => 'Open the timeline to see more messages.';
  @override
  String get searchInChat => 'Search this chat';
  @override
  String get searchNone => 'None';
  @override
  String searchCount(int at, int of) => '$at of $of';
  @override
  String get searchOlder => 'Older match';
  @override
  String get searchNewer => 'Newer match';
  @override
  String get linkLabel => 'Link';
  @override
  String get fileLabel => 'File';
  @override
  String get resizeList => 'List width, drag sideways';
  @override
  String writeTo(String hob) => 'Send $hob a message';
  @override
  String get interruptedTag => 'stopped';
  @override
  String get voiceCallStart => 'Start a call';
  @override
  String get voiceCallEnd => 'End call';
  @override
  String get voiceCallListening => 'Listening';
  @override
  String get voiceCallAutoSend => 'Your message sends after a pause.';
  @override
  String get voiceCallAwaitingInput => 'Waiting for your input';
  @override
  String get voiceCallDialing => 'Calling…';
  @override
  String get voiceCallWaiting => 'Waiting for a reply';
  @override
  String get voiceCallSpeaking => 'Hob is speaking';
  @override
  String get voiceCallMicOff => 'The microphone is off.';

  @override
  String get voiceCallSpeakToInterrupt => 'Start speaking to interrupt.';
  @override
  String get voiceCallPaused => 'Microphone is off';
  @override
  String get voiceCallMute => 'Mute';
  @override
  String get voiceCallHangUp => 'Hang up';
  @override
  String get voiceCallEnableMicrophone => 'Turn on microphone';
  @override
  String get voiceCallNotReady => 'Call can’t start yet';
  @override
  String get voiceCallNeedsVoice =>
      'Enable a text-to-speech voice for the app language in your device settings.';
  @override
  String get voiceCallOutputMuted =>
      'Turn up the volume or unmute your device so you can hear Hob.';
  @override
  String get voiceCallOutputUnavailable =>
      'Choose a speaker in sound settings or connect headphones.';
  @override
  String get voiceCallPrepareFailed => 'Audio could not be set up. Try again.';
  @override
  String get voiceCallUnavailable =>
      'The call ended. Check the chat for a reply.';

  @override
  String get voicePreparing => 'Getting the microphone ready…';
  @override
  String get voiceFinishing => 'Ending dictation…';
  @override
  String get voiceMicrophone =>
      'Allow microphone and speech recognition access for HobCrew in your device settings.';
  @override
  String get voiceDictationUnavailable =>
      'Dictation in this language is unavailable right now. You can type your message.';
  @override
  String get voiceNoWords => 'I couldn’t make that out. Try again.';
  @override
  String get voiceReadMessage => 'Read aloud';
  @override
  String get voiceStopReading => 'Stop reading';
  @override
  String get hobSpeechSettings => 'Voice and language';
  @override
  String get hobSpeechLanguage => 'Reading language';
  @override
  String get hobSpeechVoice => 'Voice';
  @override
  String get hobSpeechAppLanguage => 'Use app language';
  @override
  String get hobSpeechDefaultVoice => 'Default voice';
  @override
  String get hobSpeechPreview => 'Play sample';
  @override
  String get hobSpeechSample => 'Hi! This is how I’ll read my replies to you.';
  @override
  String get hobSpeechLoading => 'Loading voices…';
  @override
  String get hobSpeechLoadFailed => 'Couldn’t load voice settings.';
  @override
  String get hobSpeechSaveFailed => 'Couldn’t save voice settings. Try again.';
  @override
  String get hobSpeechMissingVoice =>
      'The selected voice is unavailable. The default voice will be used.';
  @override
  String get hobSpeechMissingLanguage =>
      'There are no voices to choose from for this language.';
  @override
  String hobSpeechVoiceNumber(int number) => 'Voice $number';
  @override
  String get voiceReadingUnavailable =>
      'Couldn’t read this message. Check the voice for this language in your device settings.';

  @override
  String get copy => 'Copy';
  @override
  String get copied => 'Copied';
  @override
  String get thinking => 'Thinking…';
  @override
  String get insertPrompt => 'Insert';
  @override
  String get messageHint => 'Write a message';
  @override
  String get stop => 'Stop';
  @override
  String get send => 'Send';

  @override
  String get queueSend => 'Queue';

  @override
  String get queueSendFull => 'Add to queue';

  @override
  String get queueSendHint => 'The Hob will read it after its current reply.';

  @override
  String get sendOptions => 'Send options';

  @override
  String get queuedMessage => 'Queued';

  @override
  String get queueUnconfirmed =>
      'Could not confirm that the message was queued.';

  @override
  String get steerReply => 'Add to current reply';

  @override
  String get steerReplyHint => 'Pass the text to the Hob while it is replying.';

  @override
  String get steerUnavailable =>
      'The current reply can no longer be updated. Try adding your message to the queue.';

  @override
  String get steerUnconfirmed =>
      'Could not confirm the update. Check the chat before sending it again.';

  @override
  String steerAccepted(String text) => 'Added to the current reply: $text';

  // Attachments and sharing
  @override
  String get addAttachment => 'Add attachment';
  @override
  String get takePhoto => 'Take photo';
  @override
  String get choosePhotos => 'Choose photos';
  @override
  String get chooseFiles => 'Choose files';
  @override
  String get addLink => 'Add link';
  @override
  String get pasteImage => 'Paste image';
  @override
  String get noImageInClipboard => 'There is no image in the clipboard.';
  @override
  String get linkHint => 'https://…';
  @override
  String get linkInvalid =>
      'Enter a full address starting with http:// or https://';
  @override
  String get add => 'Add';
  @override
  String get removeAttachment => 'Remove attachment';
  @override
  String uploadFailed(Object error) => 'Upload failed: $error';
  @override
  String get uploadNoPath => 'The server did not return a path for the upload.';
  @override
  String get groupAttachmentUploadFailed =>
      'The file could not be added to this group chat.';
  @override
  String get groupAttachmentsUnavailable =>
      'This Hermes server does not support adding files to this group.';
  @override
  String get groupAttachmentLimits =>
      'A message can contain up to 8 files with a total size of 25 MB.';
  @override
  String get groupAttachmentDownloadFailed =>
      'The file could not be opened. Try again.';
  @override
  String attachmentTooLarge(int mb) => 'The file is larger than $mb MB.';
  @override
  String pickFailed(Object error) => 'Could not open the picker: $error';
  @override
  String get waitForUploads => 'Wait until the attachments are uploaded';
  @override
  String get linkOpenFailed => 'Could not open the link.';
  @override
  String loadRemoteImageFrom(String source) => 'Load image from $source';
  @override
  String get remoteImageLoadFailed => 'Could not load the image.';
  @override
  String get shareTitle => 'Send to a Hob';
  @override
  String shareSummary(int count) => count == 1
      ? '1 item goes into the chat; you send it yourself.'
      : '$count items go into the chat; you send them yourself.';
  @override
  String get shareNoHobs => 'There are no Hobs yet.';
  @override
  String get modelTooltip => 'Model for this chat';
  @override
  String get sessionModelTitle => 'Model for this chat';
  @override
  String get sessionModelHint =>
      'Applies to this chat only. The Hob keeps its default model.';
  @override
  String get hobDefaultTag => 'Hob\'s default';
  @override
  String get useHobDefaultModel => 'Use the Hob\'s default';
  @override
  String get sessionModelTag => 'this chat only';
  @override
  String modelSwitchDeferred(String model) =>
      '$model takes over once the current reply is done.';
  @override
  String get modelsUnavailable => 'Couldn\'t load the list of models.';
  @override
  String get reasoningLevel => 'Reasoning level';
  @override
  String get chatSettings => 'Chat settings';
  @override
  String get approvalHeading => 'Command approval';
  @override
  String get approvalScope => 'Applies to the whole Hob, not just this chat.';
  @override
  String get reasoning => 'Reasoning';
  @override
  String get approvalModeTooltip =>
      'Approval of dangerous commands (applies to the whole Hob)';
  @override
  String approvalModeLabel(String mode) => switch (mode) {
    'manual' => 'Manual',
    'smart' => 'Smart',
    'off' => 'Off',
    _ => 'Approvals',
  };
  @override
  String approvalModeHint(String mode) => switch (mode) {
    'manual' => 'Asks before every dangerous command',
    'smart' => 'Approves safe ones itself, asks only about risky ones',
    'off' => 'Never asks, runs everything right away',
    _ => mode,
  };
  @override
  String approvalTitle(String? tool) =>
      'The Hob needs your approval${tool != null ? ' ($tool)' : ''}';
  @override
  String get approvalFullCommand => 'Full command';
  @override
  String get approvalShowFullCommand => 'Show full command';
  @override
  String get approvalCommandHiddenCharacters =>
      'Hidden characters that change text direction are shown in brackets.';
  @override
  String get allowOnce => 'Allow once';
  @override
  String get allowSession => 'Allow in this chat';
  @override
  String get allowAlways => 'Always allow';
  @override
  String get deny => 'Deny';
  @override
  String get hobAsks => 'The Hob has a question';
  @override
  String get quoteMessage => 'Reply to message';
  @override
  String get removeQuote => 'Remove quote';
  @override
  String get showQuoted => 'Go to original message';
  @override
  String get quoteUnavailable =>
      'The original message is outside the loaded history.';
  @override
  String get restoredQuestion => 'Restored question';
  @override
  String timeLeft(String time) => '$time left';
  @override
  String get promptExpired => 'Time to respond has run out.';
  @override
  String get promptResolved => 'This request was already handled.';
  @override
  String get approvalWaiting => 'Waiting for your approval';
  @override
  String get clarifyWaiting => 'Answer and it carries on';
  @override
  String get orOwnAnswer => 'or write your own answer';
  @override
  String get answerHint => 'Your answer';
  @override
  String get skip => 'Skip';
  @override
  String get answer => 'Answer';

  @override
  String? toolLabel(String tool) => switch (tool) {
    'message_agent' || 'send_message' => 'message to agent',
    'skill_view' || 'skills_list' || 'skill_load' => 'skill',
    'terminal' || 'execute_code' => 'command',
    'web_search' => 'web search',
    'web_extract' || 'browser_navigate' => 'web',
    'read_file' || 'search_files' => 'files',
    'write_file' || 'patch' => 'file edit',
    'clarify' => 'question',
    'cronjob' => 'scheduled job',
    'todo' => 'to-dos',
    'memory' => 'memory',
    'delegate_task' => 'delegation',
    _ => null,
  };

  // --- chat state ----------------------------------------------------------
  @override
  String openChatFailed(Object e) => 'Couldn\'t open the chat: $e';
  @override
  String recoverFailed(Object e) =>
      'Couldn\'t restore the chat after the connection dropped: $e';
  @override
  String get chatNotReady => 'The chat isn\'t ready yet.';
  @override
  String interruptFailed(Object e) => 'Couldn\'t stop the Hob: $e';
  @override
  String modelChangeFailed(Object e) => 'Couldn\'t switch the model: $e';
  @override
  String reasoningChangeFailed(Object e) =>
      'Couldn\'t change the reasoning level: $e';
  @override
  String approvalModeChangeFailed(Object e) =>
      'Couldn\'t change the approval mode: $e';
  @override
  String approvalAnswerFailed(Object e) => 'Couldn\'t send your approval: $e';
  @override
  String clarifyAnswerFailed(Object e) => 'Couldn\'t send your answer: $e';
  @override
  String preparingTool(String? tool) => 'Preparing ${tool ?? 'a tool'}…';
  @override
  String get unknownError => 'Unknown error';
  @override
  String get interruptedNotice => 'Stopped';
  @override
  String get replyFailed => 'The reply ended with an error';

  // --- group chats ---------------------------------------------------------
  @override
  String get groupChats => 'Group chats';
  @override
  String get newGroupChat => 'New group chat';
  @override
  String get groupPickTitle => 'New group';
  @override
  String get groupPickHint => 'Pick 2 to 6 Hobs to talk together.';
  @override
  String get groupNameLabel => 'Group name';
  @override
  String groupPickCount(int picked, int max) =>
      '$picked picked of at most $max, at least 2.';
  @override
  String get create => 'Create';
  @override
  String get groupCreateFailed => 'Could not create the group chat.';
  @override
  String groupLoadFailed(String reason) =>
      'Could not load the group chat: $reason';
  @override
  String get groupSendUnconfirmed =>
      'The server did not confirm the message. Check the chat and send it again if needed.';
  @override
  String get groupDisbandUnconfirmed =>
      'The server did not confirm ending the group. Try again.';
  @override
  String groupMembers(int n) => n == 1 ? '1 Hob' : '$n Hobs';
  @override
  String get groupMessageHint => 'Message the group, @mention to assign';
  @override
  String get groupEmpty => 'Write the first message; every Hob answers.';
  @override
  String get groupOptions => 'Group options';

  @override
  String get groupAddMember => 'Add Hob';
  @override
  String get groupAddMemberUnavailable => 'Can’t add a Hob right now';
  @override
  String get groupAddMemberUnconfirmed =>
      'The server didn’t confirm the addition. Check the group members.';
  @override
  String get groupAddMemberFailed =>
      'Couldn’t add the Hob. Check the group members and try again.';
  @override
  String get groupAddMemberEmpty =>
      'All available Hobs are already in this group.';
  @override
  String groupAddMemberTitle(String name) => 'Add $name to this group?';
  @override
  String get groupAddMemberHistory =>
      'Your history stays in this chat. The new Hob may receive recent messages as context.';
  @override
  String groupMemberAdded(String name) => '$name joined the group';
  @override
  String get newGroupFromChat => 'New group from this chat';
  @override
  String get newGroupFromChatHint =>
      'Choose Hobs for the new chat. Existing messages stay in the original chat.';
  @override
  String get renameGroup => 'Rename';
  @override
  String get renameGroupTitle => 'Rename group';
  @override
  String get disbandGroup => 'End group';
  @override
  String get disbandGroupBody =>
      'The group chat ends on every device. The Hobs stop talking in it and '
      'it cannot be brought back.';
  @override
  String get disband => 'End';
  @override
  String get groupDisbanded => 'This group chat has ended.';
  @override
  String get you => 'You';
  @override
  String mention(String handle) => 'Mention @$handle';
  @override
  String get memberWaits => 'waiting for you';
  @override
  String memberStateLabel(String state) => switch (state) {
    'queued' => 'queued',
    'working' => 'working',
    'replied' => 'replied',
    'passed' => 'passed',
    'failed' => 'failed',
    'cancelled' => 'stopped',
    _ => 'idle',
  };
  @override
  String get roundCapped => 'The Hobs reached the round limit.';
  @override
  String get continueRound => 'Continue';
  @override
  String turnFailed(String member, String? reason) =>
      reason == null || reason.isEmpty
      ? '$member did not answer.'
      : '$member did not answer: $reason';
  @override
  String get turnCancelled => 'Stopped.';
  @override
  String memberAsks(String member) => '$member asks for approval';
  @override
  String memberFailed(String member) => "$member's turn failed";
  @override
  String get discardTurn => 'Discard';
  @override
  String groupWorking(String members) => 'working: $members';

  // --- scheduled jobs ------------------------------------------------------
  @override
  String get refresh => 'Refresh';
  @override
  String jobsLoadFailed(Object? e) => 'Couldn\'t load the jobs: $e';
  @override
  String get noJobs => 'This Hob has no scheduled jobs.';
  @override
  String nextRun(String when) => 'Next run: $when';
  @override
  String get paused => 'Paused';
  @override
  String lastRun(String when) => 'Last run: $when';
  @override
  String get failedTag => 'failed';
  @override
  String get jobFallback => 'Job';
  @override
  String get newJob => 'New job';
  @override
  String get jobName => 'Name';
  @override
  String get jobNameHint => 'Morning briefing';
  @override
  String get jobPrompt => 'What the Hob should do';
  @override
  String get jobPromptHint =>
      'Go through my unread email and send me the five that matter most.';
  @override
  String get whenToRun => 'When to run';
  @override
  String get freqOnce => 'Once, in…';
  @override
  String get freqHourly => 'Every hour';
  @override
  String get freqDaily => 'Every day';
  @override
  String get freqWeekdays => 'Weekdays';
  @override
  String get freqWeekly => 'Every week';
  @override
  String get freqMonthly => 'Every month';
  @override
  String get freqInterval => 'Repeat every…';
  @override
  String get freqAdvanced => 'Custom (cron)';
  @override
  String get atTime => 'At';
  @override
  String get onDay => 'Day';
  @override
  String get dayOfMonth => 'Day of the month';
  @override
  String get inHowLong => 'In';
  @override
  String get everyHowOften => 'Every';
  @override
  String get unitMinutes => 'minutes';
  @override
  String get unitHours => 'hours';
  @override
  String get unitDays => 'days';
  @override
  List<String> get weekdaysShort => const [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];
  @override
  String get cronExpression => 'Cron expression';
  @override
  String get cronInvalid => 'Enter five fields, like 0 9 * * 1-5.';
  @override
  String get numberInvalid => 'Enter a whole number from 1.';
  @override
  String get stopAfter => 'Stop after this many runs';
  @override
  String get stopAfterHelper => 'Leave it empty to run with no end.';
  @override
  String get deliverTo => 'Send the result to';
  @override
  String get deliverHistory => 'Run history only';
  @override
  String deliverChat(String hob) => 'The chat with $hob, which answers it';
  @override
  String get continuity => 'Continue from the previous run';
  @override
  String get continuityHelper =>
      'Each run sees the last one\'s output, so nothing is reported twice.';
  @override
  String get createJob => 'Create job';
  @override
  String jobCreated(String name) => '$name is scheduled';
  @override
  String get jobCreateFailed => 'Couldn\'t create the job.';
  @override
  String get runNow => 'Run now';
  @override
  String get runStarted => 'The job is running';
  @override
  String get runningNow => 'Running now';
  @override
  String get stopRun => 'Stop run';
  @override
  String get stopRunTitle => 'Stop this run?';
  @override
  String stopRunMessage(String name) =>
      'Only the current run of “$name” will stop.';
  @override
  String get keepRunning => 'Keep running';
  @override
  String runSince(String time) => 'Since $time';
  @override
  String get cronStopping => 'Stopping…';
  @override
  String get cronSent => 'Request sent';
  @override
  String get cronWaiting => 'Stopping may take a moment.';
  @override
  String get cronStopped => 'Run stopped';
  @override
  String get cronStoppedTag => 'Stopped';
  @override
  String get cronFinished => 'Run complete';
  @override
  String get cronFinishedTag => 'Completed';
  @override
  String get cronDelivered => 'Delivered';
  @override
  String get cronQueued => 'Awaiting delivery';
  @override
  String get cronDeliveryFailed => 'Delivery failed';
  @override
  String get cronDeliveredInfo =>
      'The task finished and the result reached the chat.';
  @override
  String get cronQueuedInfo =>
      'The task finished. The result is waiting to be sent to the chat.';
  @override
  String get cronDeliveryFailedInfo =>
      'The task finished, but the result could not be delivered to the chat.';
  @override
  String get cronRunAgainHint =>
      '“Run now” runs the whole task again and prepares a new result.';
  @override
  String get cronCheckHint =>
      'You can check the delivery status without running the task again.';
  @override
  String get cronGotIt => 'Got it';
  @override
  String get cronFailed => 'Run failed';
  @override
  String get cronUnknown => 'Could not verify the run status';
  @override
  String get cronCheck => 'Check status';
  @override
  String get cronUnsupported => 'This server does not support stopping runs.';
  @override
  String get cronChanged => 'The original run is no longer active.';
  @override
  String cronNext(String when) => 'Next run $when';
  @override
  String get jobOn => 'On';
  @override
  String jobUpdateFailed(Object? e) => 'Couldn\'t change the job: $e';
  @override
  String get deleteJob => 'Delete job';
  @override
  String deleteJobTitle(String name) => 'Delete $name?';
  @override
  String get deleteJobMessage =>
      'The job leaves the server and won\'t run again. This can\'t be undone.';
  @override
  String get jobDeleted => 'Job deleted';
  @override
  String get jobCustomSchedule => 'Custom schedule';
  @override
  String jobRelativeSchedule(String duration, bool repeats) =>
      repeats ? 'Interval: $duration' : 'Once in $duration';
  @override
  String get scheduleLabel => 'Schedule';
  @override
  String get resultLabel => 'Result';
  @override
  String chatWith(String hob) => 'Chat with $hob';
  @override
  String repeatProgress(int done, int times) => '$done of $times runs done';
  @override
  String get promptLabel => 'Prompt';
  @override
  String get lastErrorLabel => 'Last error';
  @override
  String get lastRunLabel => 'Last run';
  @override
  String get showMore => 'Show all';
  @override
  String get showLess => 'Show less';
  @override
  String get runHistory => 'Run history';
  @override
  String get noRuns => 'This job hasn\'t run yet.';
  @override
  String get runsLoadFailed => 'Could not load the run history.';
  @override
  String runDuration(String d) => 'took $d';
  @override
  String toolCallCount(int n) => n == 1 ? '1 tool' : '$n tools';
  @override
  String get originalJobOutput => 'Original job output';
  @override
  String get scheduledRun => 'Scheduled job';
  @override
  String scheduledRunPrompt(String job) => 'Scheduled job: $job';
  @override
  String messageFromHob(String? sender) =>
      sender == null ? 'Message from another Hob' : 'Message from $sender';
  @override
  String replyTo(String? sender) =>
      sender == null ? 'Reply' : 'Reply to $sender';
  @override
  String get withReply => 'answered';
  @override
  String get delegationDone => 'Background task done';
  @override
  String get delegationBatch => 'Background tasks finished';
  @override
  String get delegationFailed => 'Subtask failed';
  @override
  String get processDone => 'Background process ended';

  // --- biometric lock ------------------------------------------------------
  @override
  String unlockWith(BiometricKind kind) => 'Unlock with ${_name(kind)}';
  @override
  String signInWith(BiometricKind kind) => 'Sign in with ${_name(kind)}';
  @override
  String biometricSetting(BiometricKind kind) => 'Unlock with ${_name(kind)}';

  static String _name(BiometricKind kind) => switch (kind) {
    BiometricKind.faceId => 'Face ID',
    BiometricKind.touchId => 'Touch ID',
    BiometricKind.fingerprint => 'fingerprint',
    BiometricKind.face => 'face',
    BiometricKind.generic => 'biometrics',
  };
  @override
  String get biometricSettingHint =>
      'When the app starts and after a minute away. Sign in without typing '
      'the password.';
  @override
  String get biometricReason => "Confirm it's you";
  @override
  String get locked => 'Locked';
  @override
  String get signInWithPassword => 'Sign in with password';
  @override
  String get biometricFailed => "Couldn't verify you. Try again.";
  @override
  String get biometricUnavailable =>
      "Biometrics aren't available right now. Sign in with your password.";

  // --- settings ------------------------------------------------------------
  @override
  String get security => 'Security';
  @override
  String get about => 'About';
  @override
  String get appVersion => 'Version';
  @override
  String get signedInAs => 'Signed in as';
  @override
  String get licenses => 'Licenses';
  @override
  String get licensesHint => 'The Geist typeface and open-source libraries';
  @override
  String get technologies => 'Technology';
  @override
  String get hermesAttribution =>
      'Hobs run on Hermes Agent, an open-source platform by Nous Research '
      'available under the MIT license.';
  @override
  String get hermesProjectLink => 'Hermes Agent project';
  @override
  String get hermesLicenseLink => 'MIT license';
  @override
  String get language => 'Language';
  @override
  String get languageSystem => 'Same as device';
  @override
  String languageSystemNow(String name) => 'Now: $name';
  @override
  String get languageName => 'English';
  @override
  String get appearanceSystem => 'Follow system';
  @override
  String get appearanceLight => 'Light';
  @override
  String get appearanceDark => 'Dark';

  // --- notifications -------------------------------------------------------
  @override
  String get notifications => 'Notifications';
  @override
  String get notificationPrivacy => 'Notification previews';
  @override
  String get privacyPrivate => 'Private';
  @override
  String get privacyStandard => 'Standard';
  @override
  String get privacyDetailed => 'Detailed';
  @override
  String get detailedSummary => 'Hob name and message preview';
  @override
  String get privateHint => 'Hide names and message text';
  @override
  String get standardHint => 'Hob name and reason for the alert';
  @override
  String get detailedHint =>
      'We send previews through notification services. They may appear on your lock screen.';
  @override
  String get privacyPending =>
      'We couldn’t confirm the change. Notifications may still use your previous setting.';
  @override
  String get notifyPrivate => 'You have a new notification.';
  @override
  String get notificationsSetting => 'Notify me about Hobs';
  @override
  String get notificationsHint => 'Replies, questions and approval requests.';
  @override
  String get notificationsBlocked =>
      'Allow notifications for HobCrew in your device settings.';
  @override
  String notifyApproval(String what) => 'Wants your approval: $what';
  @override
  String notifyClarify(String question) => 'Asks: $question';
  @override
  String get attentionTitle => 'Needs you';

  @override
  String get attentionPending => 'To do';

  @override
  String get attentionReplies => 'New replies';

  @override
  String get attentionApproval => 'Waiting for approval';

  @override
  String get attentionQuestion => 'Follow-up question';

  @override
  String get attentionEmpty => 'No Hobs are waiting for your decision.';

  @override
  String get attentionNoReplies => 'No new replies yet.';

  @override
  String get attentionOffline =>
      'Pending requests will appear when you reconnect.';

  @override
  String get notifyApprovalNeeded => 'A Hob needs your approval.';
  @override
  String get notifyQuestion => 'A Hob has a follow-up question.';
  @override
  String get notifyReplyDone => 'A Hob has replied.';
  @override
  String get notifyScheduled => 'Your scheduled task result is ready.';
  @override
  String get notifyGroupMessage => 'New message in a group chat.';
  @override
  String get notifyGroupApproval => 'A group chat needs your approval.';
  @override
  String get notifyGroupFailed => 'The reply failed. Retry or drop it?';
  @override
  String get notifyChannelName => 'Hobs';
  @override
  String get notifyChannelDescription =>
      'Finished replies and questions from your Hobs and group chats';

  // --- dates ---------------------------------------------------------------
  @override
  String get now => 'now';
  @override
  String get today => 'today';
  @override
  String get tomorrow => 'tomorrow';
  @override
  String get yesterday => 'yesterday';
  @override
  String weekday(int day) => const [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ][day - 1];

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  @override
  String shortDate(DateTime t) => '${t.day} ${_months[t.month - 1]}';

  // --- ready-made teams ----------------------------------------------------
  @override
  String get marketplaceLoadFailed => 'Couldn’t load the Hobs.';
  @override
  String get marketplaceTaskHeading => 'What should your Hob help with?';
  @override
  String get marketplaceTrySample => 'Show sample input';
  @override
  String get marketplaceHideSample => 'Hide sample input';
  @override
  String get marketplaceSampleOutput => 'Example result';
  @override
  String get marketplaceAddHob => 'Add Hob';
  @override
  String get marketplaceOpenChat => 'Open chat';
  @override
  String get marketplaceAccessNote =>
      'Your Hob needs a connected AI model to reply.';
  @override
  String get marketplaceAddFailed =>
      'Couldn’t add the Hob. Try again in a moment.';
  @override
  String get marketplaceInsertSample => 'Insert sample text';
  @override
  String get teamsSection => 'Teams';
  @override
  String get teamsTitle => 'Marketplace';
  @override
  String get teamsIntro =>
      'A whole team of Hobs in one tap: each with its own role and '
      'instructions, all in one folder and together in a group chat.';
  @override
  String get marketplaceHobsEmpty => 'There are no Hobs in the catalog yet.';
  @override
  String get marketplaceCreateCustomHob => 'Create your own Hob';
  @override
  String get teamsEmpty => 'There are no teams in the catalog yet.';
  @override
  String get marketplaceBrowseHobs => 'Browse Hobs';
  @override
  String teamsLoadFailed(String reason) =>
      'Could not load the team catalog: $reason';
  @override
  String teamMemberCount(int n) => n == 1 ? '1 Hob' : '$n Hobs';
  @override
  String get addTeam => 'Add team';
  @override
  String teamFolder(String name) => 'Find your Hobs in the $name folder';
  @override
  String get teamMembersHeading => 'Who joins';
  @override
  String get teamInstructions => 'Instructions (SOUL.md)';
  @override
  String get teamJobsHeading => 'Scheduled jobs';
  @override
  String get teamJobsOff =>
      'Jobs are created switched off. Turn them on in the Hob\'s profile.';
  @override
  String teamModel(String model) => 'Model $model';
  @override
  String teamHandleTaken(String wanted) =>
      '@$wanted already exists, so it gets another handle.';
  @override
  String get teamImporting => 'Setting up the team…';
  @override
  String get teamStepLookRefused =>
      'Could not save the look and folder. Fix them in the Hob\'s profile.';
  @override
  String get teamStepJobNotPaused =>
      'Could not switch the job off; it runs on its schedule.';
  @override
  String teamImportFailed(String reason) =>
      'Could not finish the team: $reason';
  @override
  String get teamFinish => 'Finish';
  @override
  String get teamDeleteCreated => 'Delete what was created';
  @override
  String get teamDeletedCreated => 'The new Hobs are deleted';
  @override
  String teamReady(String name) => '$name is ready';
  @override
  String get teamLeave => 'Leave';
  @override
  String get teamLeaveTitle =>
      'The team is not finished. The Hobs created so far stay on the server.';
}
