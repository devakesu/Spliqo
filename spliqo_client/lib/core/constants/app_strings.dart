/// Centralized string catalog for Spliqo.
abstract final class AppStrings {
  // App Info
  static const String appName = 'Spliqo';
  static const String appTagline = 'Fair bill coordination without the math';

  // Navigation Tabs
  static const String navHome = 'Home';
  static const String navActivity = 'Activity';
  static const String navProfile = 'Profile';

  // Activity Screen
  static const String activityTitle = 'Activity';
  static const String activitySubtitle = 'Splits, balances & reminders';
  static const String activityTabAction = 'Action';
  static const String activityTabAllSplits = 'All Splits';
  static const String activityYouOwe = 'You Owe';
  static const String activityToCollect = 'To Collect';
  static const String activityFinalOnlyCaption = 'From finalised splits';
  static const String activitySectionConfirmPayments = 'Confirm Payments';
  static const String activitySectionInvitesAndBills = 'Invites & Bills Due';
  static const String activitySectionYouOwe = 'You Owe';
  static const String activitySectionWaitingToCollect = 'Waiting to Collect';
  static const String activitySectionInProgressUpcoming =
      'In Progress & Upcoming';
  static const String activityAllCaughtUpTitle = 'All caught up';
  static const String activityAllCaughtUpSubtitle =
      'No pending payments, confirmations, or bills due right now.';
  static const String activityBrowseHistoryCTA = 'Browse All Splits';
  static const String activityEmptyTitle = 'No activity yet';
  static const String activityEmptySubtitle =
      'Splits, settlements, and recurring bills you host or join will appear here.';
  static const String activityStartSplitCTA = 'Start a Split';
  static const String activityNoMatchesTitle = 'No matching splits';
  static const String activityNoMatchesSubtitle =
      'Try switching status or category filters to see other splits.';
  static const String activityClearFiltersCTA = 'Clear Filters';
  static const String activityLoadError =
      'Could not load your activity right now.';
  static const String activityLoadMoreCTA = 'Load more splits';
  static const String activityStatusPayLater = 'Pay Later';
  static const String activityStatusSettled = 'Settled';
  static const String activityStatusCancelled = 'Cancelled';
  static const String activityStatusUnpaid = 'Unpaid';
  static const String activityStatusBillDue = 'Bill Due';

  // Home Screen
  static const String welcomeBack = 'Hey there!';
  static const String activeSessionsTitle = 'Active Splits';
  static const String startNewSplitCTA = 'Start a New Split';
  static const String joinWithCodeCTA = 'Join an active Split Session';
  static const String categoryFood = 'Food';
  static const String categoryTravel = 'Travel';
  static const String categorySubscriptions = 'Subscriptions';
  static const String categorySubscriptionsSubtitle =
      'Netflix, Rent, Internet, Utilities etc';
  static const String categoryOthers = 'Others';
  static const String categoryOthersSubtitle =
      'Events, Tickets, Purchases, etc';

  // Others Category Dialog
  static const String othersDialogTitle = 'Others';
  static const String othersDialogSubtitle = 'Events, Tickets, Purchases, etc';
  static const String othersDialogCloseTooltip = 'Close';
  static const String othersSubEventsTitle = 'Events & Group Trips';
  static const String othersSubEventsSubtitle =
      'Group multiple bills & settle with minimum UPI transfers';
  static const String othersSubTicketsTitle = 'Event & Movie Tickets';
  static const String othersSubTicketsSubtitle =
      'BookMyShow, concerts, seat tiers & separate F&B snacks';
  static const String othersSubPurchasesTitle = 'Casual Purchases';
  static const String othersSubPurchasesSubtitle =
      'Groceries, gifts, Blinkit, split checkouts & quick IOUs';
  static const String noActiveSessions = 'No active splits right now.';
  static const String noActiveSessionsSubtitle =
      'Start a new split for food, trips, bills, or anything shared — or join one by scanning a Spliqo QR code or opening an invite link.';
  static const String draftSplitsTitle = 'Draft Splits';
  static const String draftSplitsViewMore = 'View more';
  static const String draftSplitsAllTitle = 'All Draft Splits';
  static const String activeSplitsViewMore = 'View more';
  static const String activeSplitsAllTitle = 'All Active Splits';
  static const String eventsComingSoonMessage =
      'Events & Group Trips is coming soon.';
  static const String draftSplitsResumeError =
      'Could not open this draft. Please try again.';

  // Food Bill Entry Dialog
  static const String foodDialogTitle = 'Split a Food Bill';
  static const String foodDialogSubtitle =
      'Choose how you would like to add your restaurant bill.';
  static const String foodOptionScanTitle = 'Scan Receipt';
  static const String foodOptionScanSubtitle =
      'Auto-crop, glare fix and multi-page camera scan';
  static const String foodOptionScanBadge = 'Smart Scan';
  static const String foodOptionImportTitle = 'Import Bill';
  static const String foodOptionImportSubtitle =
      'Pick a receipt photo or PDF from your device';
  static const String foodOptionImportGallery = 'Photo from Gallery';
  static const String foodOptionImportGalleryHint = 'JPEG, PNG or WEBP';
  static const String foodOptionImportPdf = 'PDF from Storage';
  static const String foodOptionImportPdfHint = 'Up to 8 MB bill PDF';
  static const String foodOptionManualTitle = 'Enter Items Manually';
  static const String foodOptionManualSubtitle =
      'Add dishes, quantities, GST and discounts yourself';
  static const String foodDialogCloseTooltip = 'Close';

  // Food Bill Scanning Overlay
  static const String scanningTitle = 'Reading your receipt';
  static const String scanningSubtitle =
      'Hang tight while we extract dishes, quantities and GST.';
  static const String scanningStagePrepare = 'Preparing bill';
  static const String scanningStageParse = 'Reading dishes & GST';
  static const String scanningStageSave = 'Saving your draft';
  static const String scanningManualFallback = 'Enter Manually Instead';
  static const String scanningRetryCTA = 'Try Again';
  static const String scanningErrorTitle = 'Could not read this bill';
  static const String scanningPagesBadgeSingular = '1 page';
  static const String scanningPdfBadge = 'PDF Bill';

  // Food Bill Form Screen
  static const String foodBillFormTitle = 'Food Bill Details';
  static const String foodBillNameLabel = 'Restaurant or Bill Name';
  static const String foodBillNameHint = 'e.g. Paragon Restaurant';
  static const String foodBillNameRequired = 'Enter a restaurant or bill name.';
  static const String foodBillDishesHeader = 'Dishes & Drinks';
  static const String foodBillAddDishCTA = 'Add Dish';
  static const String foodBillDishNameLabel = 'Item name';
  static const String foodBillDishNameHint = 'e.g. Garlic Naan';
  static const String foodBillDishNameRequired = 'Enter an item name.';
  static const String foodBillUnitPriceLabel = 'Unit price (₹)';
  static const String foodBillUnitPriceHint = '0.00';
  static const String foodBillUnitPriceInvalid = 'Enter a valid price.';
  static const String foodBillRemoveDishTooltip = 'Remove item';
  static const String foodBillDecreaseQtyTooltip = 'Decrease quantity';
  static const String foodBillIncreaseQtyTooltip = 'Increase quantity';
  static const String foodBillDishRemoved = 'Item removed.';
  static const String foodBillUndo = 'Undo';
  static const String foodBillGstHeader = 'GST & Tax';
  static const String foodBillGstCustomPercent = 'Custom %';
  static const String foodBillGstExactAmount = 'Exact ₹';
  static const String foodBillGstPercentLabel = 'GST percentage (%)';
  static const String foodBillGstPercentHint = 'e.g. 5 or 18';
  static const String foodBillGstAmountLabel = 'Tax / GST amount (₹)';
  static const String foodBillGstAmountHint = 'e.g. 40.00';
  static const String foodBillAdjustmentsHeader = 'Extra Charges & Discounts';
  static const String foodBillServiceCharge = 'Service Charge';
  static const String foodBillDiscount = 'Discount';
  static const String foodBillRoundOff = 'Round-off';
  static const String foodBillSummaryHeader = 'Bill Summary';
  static const String foodBillSubtotalLabel = 'Subtotal';
  static const String foodBillTotalLabel = 'Total Bill';
  static const String foodBillDraftBadge = 'DRAFT';
  static const String foodBillDraftSavedPill = 'Draft saved';
  static const String foodBillUnsavedPill = 'Unsaved';
  static const String foodBillSavingPill = 'Saving…';
  static const String foodBillSaveFailedPill = 'Save failed';
  static const String foodBillSyncRetryCTA = 'Retry';
  static const String foodBillSyncReloadCTA = 'Reload';
  static const String foodBillConflictError =
      'This bill was updated elsewhere. Reload to get the latest draft.';
  static const String foodBillContinueToSplitCTA = 'Continue to Split';
  static const String foodBillContinueNextPhaseSnackbar =
      'Draft saved. Split room flow is coming in the next step.';
  static const String foodBillDeleteTooltip = 'Delete draft';
  static const String foodBillDeleteTitle = 'Delete this draft?';
  static const String foodBillDeleteMessage =
      'This will permanently delete this draft and all its items.';
  static const String foodBillDeleteConfirmCTA = 'Delete';
  static const String foodBillCancelCTA = 'Cancel';
  static const String foodBillDeletedSnackbar = 'Draft deleted.';
  static const String foodBillAiNotice =
      'Auto-filled from your bill. Please double-check prices and GST before saving.';
  static const String foodBillAiFlagNotice =
      'Auto-filled with a small math difference. Please verify line items and totals.';
  static const String foodBillInspectReceipt = 'Inspect Bill';
  static const String foodBillPdfAttached = 'PDF bill attached';
  static const String foodBillSaveCTA = 'Save Bill Draft';
  static const String foodBillSaveChangesCTA = 'Save Changes';
  static const String foodBillDoneCTA = 'Done';
  static const String foodBillSavedSnackbar =
      'Draft saved. You can resume this bill later.';
  static const String foodBillUpdatedSnackbar = 'Changes saved to your draft.';
  static const String foodBillDiscardTitle = 'Discard unsaved changes?';
  static const String foodBillDiscardMessage =
      'You have edits that have not been saved to your draft yet.';
  static const String foodBillKeepEditingCTA = 'Keep Editing';
  static const String foodBillDiscardCTA = 'Discard';
  static const String foodBillItemCapError =
      'A bill can have at most 200 individual units after expanding quantities.';
  static const String foodBillTotalCapError =
      'Total bill must be between ₹0.01 and ₹1,00,000.00.';
  static const String foodBillAddOneItemError =
      'Add at least one dish to save the bill.';
  static const String foodBillMetadataHeader = 'Bill Metadata';
  static const String foodBillMetadataSubtitle =
      'Invoice numbers, GSTIN, date, payment method & other details';
  static const String foodBillAddMetadataCTA = 'Add';
  static const String foodBillMetadataKeyLabel = 'Field name';
  static const String foodBillMetadataKeyHint = 'e.g. Table No';
  static const String foodBillMetadataValueLabel = 'Value';
  static const String foodBillMetadataValueHint = 'Enter value';
  static const String foodBillMetadataEmpty =
      'No extra bill details yet. Tap + Add to record invoice no, GSTIN, date, or payment method.';
  static const String foodBillRemoveMetadataTooltip = 'Remove detail';

  // Active Room Screen (Screen 2)
  static const String activeRoomTitle = 'Live Split';
  static const String liveSessionBadge = 'Live session';
  static const String reviewingPhaseBadge = 'Reviewing Phase';
  static const String activeSplitHostBadge = 'Host';
  static const String activeSplitJoinedBadge = 'Joined';
  static const String activeSplitLivePill = 'Live';
  static const String activeSplitReviewingPill = 'Reviewing';
  static const String activeSplitSettlingPill = 'Settling';
  static const String activeSplitPendingPill = 'Pending Confirmation';
  static const String activeSplitConfirmPill = 'Confirm Payments';
  static const String estimatedShareTitle = 'YOUR CURRENT ESTIMATED SHARE';
  static const String estimatedTag = 'Estimated';
  static const String doneSelectingCTA = 'Done Selecting';
  static const String selectionCompleted = 'Selection Completed';
  static const String selectionLockedNotice =
      'Your selections are locked. Share updates live as others finish.';
  static const String reviewAndFinalizeTooltip = 'Review & Finalise';
  static const String startingSplitCTA = 'Starting split…';
  static const String inviteSheetTitle = 'Invite Friends to Join';
  static const String inviteSheetSubtitle =
      'Friends can scan this QR code with Spliqo or share the link. Joining stays open while you claim items.';
  static const String inviteWaitingSubtitle = 'Waiting for friends to scan…';
  static const String inviteCopyLinkCTA = 'Copy Link';
  static const String inviteShareCTA = 'Share Invite';
  static const String inviteLinkCopied = 'Invite link copied to clipboard.';
  static const String inviteResetCTA = 'Reset QR & Link';
  static const String inviteResettingCTA = 'Resetting…';
  static const String inviteResetTitle = 'Reset QR code & link?';
  static const String inviteResetMessage =
      'The current QR code and link will stop working immediately. Anyone who has already joined stays in the split.';
  static const String inviteResetConfirmCTA = 'Reset Link';
  static const String inviteResetSuccess = 'New QR code and invite link ready.';
  static const String inviteStartClaimingCTA = 'Start Claiming Your Items';
  static const String inviteBackToSplitCTA = 'Back to Split';
  static const String inviteLoadError =
      'Could not load an invite QR right now. Please try again.';
  static const String filterAll = 'All';
  static const String filterMine = 'Mine';
  static const String filterUnclaimed = 'Unclaimed';
  static const String unclaimedTag = 'Unclaimed';
  static const String allItemsClaimedBadge = 'All claimed';
  static const String soloHostCompletedBanner =
      'Your picks are locked! Invite friends with the QR code, or lock the room when ready to review.';
  static const String guestReviewingBanner =
      'Everyone is done selecting. Waiting for the host to review and finalise the bill.';
  static const String zeroItemsDoneTitle = 'Finish with ₹0.00?';
  static const String zeroItemsDoneMessage =
      'You have not claimed any items yet. Locking your selection now means you will only be billed if the host assigns an unclaimed item to you.';
  static const String zeroItemsDoneConfirmCTA = 'Yes, Done';
  static const String leaveSplitAction = 'Leave Split';
  static const String leaveSplitTitle = 'Leave this split?';
  static const String leaveSplitMessage =
      'Your claimed items will be released so others can update their shares. You can rejoin later if the split is still active.';
  static const String leaveSplitConfirmCTA = 'Leave';
  static const String leftSplitSnackbar = 'You left the split.';
  static const String cancelSplitAction = 'Cancel Split';
  static const String cancelSplitTitle = 'Cancel this split?';
  static const String cancelSplitMessage =
      'This will close the room for everyone and deactivate the invite QR and link. This cannot be undone.';
  static const String cancelSplitConfirmCTA = 'Cancel Split';
  static const String cancelledSplitSnackbar = 'Split cancelled.';
  static const String removeParticipantTooltip = 'Remove participant';
  static const String removeParticipantTitle = 'Remove participant?';
  static const String removeParticipantConfirmCTA = 'Remove';
  static const String participantRemovedSnackbar = 'Participant removed.';
  static const String terminalCancelledTitle = 'Split Cancelled';
  static const String terminalCancelledSubtitle =
      'The host cancelled this split. No final amounts were created.';
  static const String terminalRemovedTitle = 'Removed from Split';
  static const String terminalRemovedSubtitle =
      'You are no longer a participant in this split.';
  static const String backToHomeCTA = 'Back to Home';
  static const String emptyFilterMine = 'Tap dishes you had to claim them.';
  static const String emptyFilterUnclaimed = 'Every dish has been claimed!';
  static const String tableQrTooltip = 'Table QR & Invite';
  static const String keepSplitCTA = 'Keep Split';

  // Host Review Screen (Screen 3)
  static const String hostReviewTitle = 'Final Review';
  static const String unresolvedCostsBanner = 'Unresolved Items';
  static const String finalizeBillCTA = 'Finalise Bill & Generate Shares';
  static const String resolveUnclaimedCTA = 'Resolve Unclaimed Items';

  // Settlement Screen (Screen 4)
  static const String settlementTitle = 'Final Settlement';
  static const String finalShareTitle = 'YOUR FINAL SHARE';
  static const String finalTag = 'Final';
  static const String payMyShare = 'Pay my share';
  static const String letHostCover = 'Let host cover';
  static const String payWithUpiApp = 'Pay with UPI App';
  static const String markAsPaid = 'Mark as Paid (Notify Host)';
  static const String waitingForHostConfirmation =
      'Waiting for host to confirm your payment.';
  static const String paymentConfirmedByHost = 'Payment confirmed by host!';
  static const String hostCoveredShare = 'Host has covered your share!';

  // Profile / Settings Screen
  static const String profileTitle = 'My Profile';
  static const String signOutLabel = 'Sign out';
  static const String usernameCardTitle = 'Username';
  static const String usernameCardSubtitle =
      'Shown to friends at the table and on split summaries.';
  static const String usernameLabel = 'Display name';
  static const String usernameHint = 'How friends see you at the table';
  static const String saveUsernameCTA = 'Save Username';
  static const String payoutSettingsTitle = 'UPI Payout Details';
  static const String payoutSettingsSubtitle =
      'Add your 10-digit UPI mobile number and up to 5 UPI IDs for quick splits.';
  static const String upiMobileLabel = 'UPI Phone Number';
  static const String upiMobileClarification =
      'Enter your UPI mobile number — not a UPI number.';
  static const String upiMobileHint = '9876543210';
  static const String upiIdsLabel = 'UPI IDs';
  static const String addMoreUpiCTA = 'Add another UPI ID';
  static const String maxUpiIdsReached = 'Maximum of 5 UPI IDs added';
  static const String saveUpiCTA = 'Save Payout Details';
  static const String confirmSaveTitle = 'Confirm payout changes';
  static const String confirmSaveCTA = 'Confirm & Save';
  static const String unsavedChangesTitle = 'Save your changes?';
  static const String unsavedChangesMessage =
      'You have unsaved changes to your payout profile. Do you want to save them before leaving?';
  static const String discardChangesCTA = 'Discard';
  static const String saveBeforeLeavingCTA = 'Yes, save';

  // Join Screen & Sheet
  static const String joinTitle = 'Join a Split';
  static const String joinSheetSubtitle =
      "Scan a Spliqo QR code or paste your host's invite link.";
  static const String joinScannerHint = 'Point at a Spliqo QR code';
  static const String joinInvalidQrHint = 'Not a Spliqo QR code';
  static const String joinQrFilledTitle = 'Invite link ready';
  static const String joinScanAgainCTA = 'Scan again';
  static const String joinCodeLabel = 'Invite Link or Token';
  static const String joinCodeHint = 'Paste invite link or scan QR';
  static const String joinPreviewSessionLabel = 'SPLIT SESSION';
  static const String joinPreviewReadyBadge = 'Ready to join';
  static const String joinPreviewAlreadyJoinedBadge = 'Already joined';
  static const String joinPreviewCheckingLabel = 'Checking invite...';
  static const String enterRoomCodePlaceholder = 'Enter invite code';
  static const String displayNamePlaceholder = 'Your Display Name';
  static const String joinRoomCTA = 'Join Split';

  // Errors & Fallbacks
  static const String genericError = 'Something unexpected happened.';
  static const String upiAppNotAvailableTitle = 'UPI App Not Available';
  static const String upiFallbackMessage =
      'No installed UPI app could open this payment intent. You can copy the payment URI string below to pay via your bank app:';
  static const String copyIntentCTA = 'Copy Intent';

  // Authentication & Onboarding
  static const String brandTaglineShort = 'SPLIT IT RIGHT.';
  static const String loginTitle = 'Welcome back!';
  static const String loginSubtitle =
      'Split bills, trips & fun times with your favorite humans.';
  static const String signupTitle = 'Create account';
  static const String signupSubtitle =
      'Join Spliqo to split any expense, track shares, and settle via UPI.';
  static const String continueWithGoogle = 'Continue with Google';
  static const String signUpWithGoogle = 'Sign up with Google';
  static const String orSignInWithEmail = 'or sign in with email';
  static const String orSignUpWithEmail = 'or sign up with email';
  static const String displayNameLabel = 'Display name';
  static const String displayNameHint = 'How friends see you at the table';
  static const String confirmPasswordLabel = 'Confirm password';
  static const String createAccountButton = 'Create account';
  static const String alreadyHaveAccount = 'Already have an account?';
  static const String completeProfileTitle = 'Almost there!';
  static const String completeProfileSubtitle =
      'Confirm or update the display name your friends will see.';
  static const String continueCTA = 'Continue';
  static const String passwordTab = 'Password';
  static const String emailOtpTab = 'Email OTP';
  static const String emailLabel = 'Email address';
  static const String emailHint = 'you@example.com';
  static const String passwordLabel = 'Password';
  static const String passwordHint = '••••••••';
  static const String passwordRequired = 'Password is required.';
  static const String showPasswordTooltip = 'Show password';
  static const String hidePasswordTooltip = 'Hide password';
  static const String forgotPassword = 'Forgot password?';
  static const String resetPasswordTitle = 'Reset password';
  static const String resetPasswordSubtitle =
      'We will send a 6-digit recovery code to your registered email.';
  static const String sendRecoveryCode = 'Send recovery code';
  static const String signInCTA = 'Sign in';
  static const String sendEmailCodeCTA = 'Send email code';
  static const String emailOtpHelper =
      'We will email you a 6-digit one-time code.';
  static const String newToSpliqo = 'New to Spliqo?';
  static const String createAccountCTA = 'Create an account';
  static const String verifyOtpTitle = 'Verify your email';
  static const String verifyEmailOtpSubtitle =
      'Enter the 6-digit verification code sent to';
  static const String pasteCodeCTA = 'Paste code';
  static const String noOtpInClipboard = 'No 6-digit code found in clipboard.';
  static const String verifyCodeCTA = 'Verify code';
  static const String resendCodeCTA = 'Resend verification code';
  static const String clearKeypadTooltip = 'Clear';
  static const String backspaceKeypadTooltip = 'Backspace';
  static const String privacyClaimsNotice =
      'Item claims and your display name are visible to session members to enable shared splits.';
  static const String rateLimitNotice =
      'Too many attempts. Please wait a moment before trying again.';

  // Travel (Auto / Taxi, Bus / Metro, Train)
  static const String travelDialogTitle = 'Split Travel';
  static const String travelDialogSubtitle =
      'Choose how you travelled together.';
  static const String travelDialogCloseTooltip = 'Close travel dialog';
  static const String travelSubAutoTitle = 'Auto / Taxi / Fuel';
  static const String travelSubAutoSubtitle =
      'Shared cab, auto fare, self-drive fuel & tolls';
  static const String travelSubBusMetroTitle = 'Bus / Metro';
  static const String travelSubBusMetroSubtitle =
      'KSRTC, private bus strips & Metro QR tickets';
  static const String travelSubTrainTitle = 'Train';
  static const String travelSubTrainSubtitle =
      'IRCTC e-tickets & platform counter tickets';
  static const String comingSoonBadge = 'Coming soon';
  static const String rideSplitTitle = 'Auto / Taxi / Fuel';
  static const String rideSplitSubtitle = 'Shared segments & fuel split';
  static const String rideVehicleAuto = 'Auto';
  static const String rideVehicleTaxi = 'Taxi / Cab';
  static const String rideVehicleSelfDrive = 'Self-Drive';
  static const String rideDistanceAuto = 'Auto Route';
  static const String rideDistanceManual = 'Manual km';
  static const String rideDistanceEqual = 'Equal Legs';
  static const String rideAddStopCTA = 'Add Stop';
  static const String rideFullRideLabel = 'Full Ride';
  static const String rideSelectStopsLabel = 'Select Stops';
  static const String rideBoardedAtLabel = 'Boarded at';
  static const String rideDroppedAtLabel = 'Dropped at';
  static const String rideRidersTitle = 'Riders';
  static const String rideRouteTitle = 'Route & Stops';
  static const String rideChargesTitle = 'Fare & Charges';
  static const String rideBaseFareLabel = 'Base Fare';
  static const String rideRentalLabel = 'Vehicle / Rental';
  static const String rideFuelLabel = 'Fuel Cost';
  static const String rideTollsLabel = 'Tolls';
  static const String rideOtherChargesLabel = 'Parking / Waiting / Other';
  static const String rideTaxLabel = 'GST / Tax';
  static const String rideDiscountLabel = 'Discount (−)';
  static const String travelEntryTitle = 'Add Tickets';
  static const String travelEntrySubtitle =
      'Scan one or multiple tickets — we check for duplicates automatically.';
  static const String travelOptionScanTitle = 'Scan Tickets';
  static const String travelOptionScanSubtitle =
      'Use camera to scan paper bus strips, Metro QRs or printouts';
  static const String travelOptionImportTitle = 'Import Tickets';
  static const String travelOptionImportSubtitle =
      'Pick multiple screenshots or a PDF e-ticket';
  static const String travelOptionImportGallery = 'Gallery Photos (multi)';
  static const String travelOptionImportGalleryHint =
      'Up to 5 ticket images at once';
  static const String travelOptionImportPdf = 'PDF E-Ticket';
  static const String travelOptionImportPdfHint = 'IRCTC / RedBus PDF ticket';
  static const String travelOptionManualTitle = 'Enter Manually';
  static const String travelOptionManualSubtitle =
      'Add ticket fares or passenger rows yourself';
  static const String travelAddTicketCTA = 'Add Ticket';
  static const String travelAssignToPrompt = 'Assign to...';
  static const String travelAutoMatchedBadge = 'Matched';
  static const String travelWaitlistedBadge = 'WL';
  static const String travelCancelledBadge = 'CAN';
  static const String travelMultiTicketToggle = 'Multiple tickets per person';
  static const String travelFeeModeTitle = 'Fee Split';
  static const String travelFeeSmart = 'Smart';
  static const String travelFeeEqual = 'Equal';
  static const String travelFeeProportional = 'Proportional';
  static const String travelFeeSmartHint =
      'Flat convenience fees split equally; PG & GST split by fare.';
  static const String travelFeeEqualHint =
      'All fees and taxes split equally across ticket holders.';
  static const String travelFeeProportionalHint =
      'All fees and taxes split proportionally by ticket fare.';
  static const String travelDuplicateTitle = 'Possible Duplicate Ticket';
  static const String travelDuplicateSkip = 'Skip Duplicate';
  static const String travelDuplicateKeep = 'Keep Anyway';
  static const String travelContactBadge = 'Contact';
  static const String travelAddContactsCTA = 'Contacts';
  static const String travelAddNameCTA = 'Add Name';
  static const String travelOpenRoomCTA = 'Open Room';
  static const String travelReviewFinalizeCTA = 'Review & Finalize';
  static const String travelSlotInviteTooltip = 'Share invite for this ticket';
  static const String travelPlaceholderNote =
      'Only display names are added. Phone numbers stay on your device.';
  static const String activeSplitNotAcceptedPill = 'Not accepted yet';
  static const String travelCategoryBadge = 'Travel';
  static const String travelQrInviteCTA = 'QR';
  static const String travelInviteSheetTitle = 'Trip Split Invitation';
  static const String travelParticipantWaitingTitle = 'Waiting for host';
  static const String travelPayProviderCTA = 'Pay Directly to Provider';

  // Amount Calculator Popup
  static const String calculatorTapHint = 'Tap to calculate';
  static const String calculatorExpressionHint = 'Enter amount or expression';
  static const String calculatorPlaceholder = '0.00';
  static const String calculatorApplyCTA = 'Apply';
  static const String calculatorClearAmountCTA = 'Clear Amount';
  static const String calculatorCloseTooltip = 'Close calculator';
  static const String calculatorClearAllTooltip = 'Clear all';
  static const String calculatorBackspaceTooltip = 'Backspace';
  static const String calculatorPercentTooltip = 'Percent';
  static const String calculatorDivideTooltip = 'Divide';
  static const String calculatorMultiplyTooltip = 'Multiply';
  static const String calculatorSubtractTooltip = 'Subtract';
  static const String calculatorAddTooltip = 'Add';
  static const String calculatorEqualsTooltip = 'Calculate result';
  static const String calculatorDecimalTooltip = 'Decimal point';
  static const String calculatorDoubleZeroTooltip = 'Double zero';
  static const String calculatorDivisionByZeroError = 'Cannot divide by zero';
  static const String calculatorNegativeError = 'Amount cannot be negative';
  static const String calculatorZeroNotAllowedError =
      'Enter an amount greater than ₹0.00';
  static const String calculatorInvalidExpressionError = 'Enter a valid amount';

  // Phase 3: Subscriptions (Fixed & Variable Recurring)
  static const String subscriptionsTitle = 'Subscriptions';
  static const String subscriptionsSubtitle =
      'Auto-split recurring bills & utilities';
  static const String subscriptionsNewCTA = 'New Subscription';
  static const String subscriptionsEmptyTitle = 'No recurring splits yet';
  static const String subscriptionsEmptySubtitle =
      'Set up Fixed plans (Netflix, WiFi, Rent) for auto-finalised cycles, or Variable bills (Electricity, Gas, Water) that alert you to scan each month.';
  static const String subscriptionsPayAllOverdueTitle = 'Overdue Subscriptions';
  static const String subscriptionsActionNeededTitle = 'Bills Ready to Enter';
  static const String subscriptionsHostPendingTitle = 'Pending Confirmations';
  static const String subscriptionsYourPlansTitle = 'Your Subscriptions';
  static const String subscriptionsModeFixed = 'Fixed';
  static const String subscriptionsModeVariable = 'Variable';
  static const String subscriptionsModeFixedHint =
      'Auto-finalises each cycle and notifies members.';
  static const String subscriptionsModeVariableHint =
      'Creates a draft cycle and alerts only you to scan or enter the bill.';
  static const String subscriptionsPausedBadge = 'Paused';
  static const String subscriptionsActiveBadge = 'Active';
  static const String subscriptionsRunNowCTA = 'Run Cycle Now';
  static const String subscriptionsEnterBillTitle = 'Enter Variable Bill';
  static const String subscriptionsScanBillCTA = 'Scan or Import Bill';
  static const String subscriptionsFinalizeCycleCTA =
      'Finalise Cycle & Generate Shares';
  static const String subscriptionsOverridePayerCTA = 'Override Payer';
  static const String subscriptionsMonthEndNote =
      'Dates 29-31 clamp automatically to the last day of shorter months.';
  static const String subscriptionsSoftChurnNote =
      'Removed members are paused so past cycle history stays intact.';
}
