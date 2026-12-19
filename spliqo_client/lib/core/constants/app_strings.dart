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

  // Home Screen
  static const String welcomeBack = 'Hey there!';
  static const String activeSessionsTitle = 'Active Splits';
  static const String recentSessionsTitle = 'Past Gatherings';
  static const String startNewSplitCTA = 'Start a New Split';
  static const String joinWithCodeCTA = 'Join an active Split Session';
  static const String categoryFood = 'Food';
  static const String categoryTravel = 'Travel';
  static const String categorySubscriptions = 'Subscriptions';
  static const String categorySubscriptionsSubtitle =
      'Netflix, Rent, Internet, Utilities etc';
  static const String categoryOthers = 'Others';
  static const String categoryOthersSubtitle = 'Events, Tickets, Fuel etc';
  static const String noActiveSessions = 'No active splits right now.';
  static const String noActiveSessionsSubtitle =
      'Start a new split for food, trips, bills, or anything shared — or join one using a 6-character room code.';
  static const String draftSplitsTitle = 'Draft Splits';
  static const String draftSplitsViewMore = 'View more';
  static const String draftSplitsAllTitle = 'All Draft Splits';
  static const String draftSplitsResumeError =
      'Could not open this draft. Please try again.';

  // Receipt Review Screen (Screen 1)
  static const String receiptReviewTitle = 'Receipt Draft';
  static const String parseReceiptButton = 'Upload Receipt Image';
  static const String activateSessionCTA = 'Activate Room & Invite Friends';
  static const String lineItemsHeader = 'Detected Items';
  static const String billSummaryHeader = 'Bill Summary';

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
  static const String activeRoomTitle = 'Dinner Room';
  static const String liveSessionBadge = 'Live session';
  static const String reviewingPhaseBadge = 'Reviewing Phase';
  static const String estimatedShareTitle = 'YOUR CURRENT ESTIMATED SHARE';
  static const String estimatedTag = 'Estimated';
  static const String doneSelectingCTA = 'Done Selecting';
  static const String selectionCompleted = 'Selection Completed';
  static const String selectionLockedNotice =
      'Your selections are locked. Share updates live as others finish.';
  static const String reviewAndFinalizeTooltip = 'Review & Finalise';

  // Host Review Screen (Screen 3)
  static const String hostReviewTitle = 'Host Final Review';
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
      "Scan a Spliqo QR code or enter your host's invite code.";
  static const String joinScannerHint = 'Point at a Spliqo QR code';
  static const String joinInvalidQrHint = 'Not a Spliqo QR code';
  static const String joinQrFilledTitle = 'Invite code filled';
  static const String joinScanAgainCTA = 'Scan again';
  static const String joinCodeLabel = 'Invite Code';
  static const String joinCodeHint = 'e.g. SPL7X2 or paste invite link';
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
}
