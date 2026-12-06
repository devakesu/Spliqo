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
  static const String welcomeBack = 'Hey there! ✨';
  static const String activeSessionsTitle = 'Active Splits';
  static const String recentSessionsTitle = 'Past Gatherings';
  static const String startNewSplitCTA = 'Start a New Split';
  static const String joinWithCodeCTA = 'Join with Code';
  static const String noActiveSessions = 'No active splits right now.';
  static const String noActiveSessionsSubtitle =
      'Snap a restaurant receipt or join a table using a 6-character room code.';

  // Receipt Review Screen (Screen 1)
  static const String receiptReviewTitle = 'Receipt Draft';
  static const String parseReceiptButton = 'Upload Receipt Image';
  static const String activateSessionCTA = 'Activate Room & Invite Friends';
  static const String lineItemsHeader = 'Detected Items';
  static const String billSummaryHeader = 'Bill Summary';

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

  // Join Screen
  static const String joinTitle = 'Join a Split';
  static const String enterRoomCodePlaceholder = 'Enter 6-character room code';
  static const String displayNamePlaceholder = 'Your Name at Table';
  static const String joinRoomCTA = 'Join Room';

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
