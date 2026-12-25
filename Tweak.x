#import "Tweak.h"

// valueForKey: raises on an ivar that has been renamed rather than returning
// nil, and an exception here is a safe mode.
static id ivarValue(id object, const char *name) {
  Ivar ivar = class_getInstanceVariable([object class], name);
  return ivar ? object_getIvar(object, ivar) : nil;
}

static NSParagraphStyle *centeredParagraphStyle(void) {
  static NSParagraphStyle *style = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    NSMutableParagraphStyle *centered = [[NSMutableParagraphStyle alloc] init];
    centered.alignment = NSTextAlignmentCenter;
    style = centered;
  });
  return style;
}

// The setting comes out of a managed configuration payload, so its type is not
// ours to assume.
static NSNumber *maxInactivitySetting(MCProfileConnection *connection) {
  id value = [connection userValueForSetting:@"maxInactivity"];
  return [value isKindOfClass:NSNumber.class] ? value : nil;
}

// The volume sliders are a subclass of CCUIContinuousSliderView, so the class
// says nothing about which module a slider belongs to.
static BOOL sliderIsInDisplayModule(UIView *slider) {
  static NSBundle *displayModule = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    // A nil class answers with the main bundle, which would match every slider.
    Class module = %c(CCUIDisplayBackgroundViewController);
    if (module) displayModule = [NSBundle bundleForClass:module];
  });

  for (UIResponder *responder = slider.nextResponder; responder;
       responder = responder.nextResponder)
    if ([responder isKindOfClass:UIViewController.class] &&
        [[NSBundle bundleForClass:responder.class] isEqual:displayModule])
      return YES;

  return NO;
}

// The sizes chosen on the 14 Pro Max, kept in proportion elsewhere. The
// collapsed tile scales with its own width, 61.3 there, as BetterCCVolume does
// beside it, so two tiles of one width always match. The rest scale with the
// module's own slider width, 150 there. Half points keep the font cache small.
static CGFloat percentSize(CGFloat width, BOOL added) {
  CGFloat expandedWidth = CCUISliderExpandedContentModuleWidth();
  CGFloat size;
  if (added)
    size = 20 * expandedWidth / 150;
  else if (width >= expandedWidth * .9)
    size = 25 * expandedWidth / 150;
  else
    size = 16 * width / 61.3;
  return roundf(size * 2) / 2;
}

static UIFont *percentFont(CGFloat size) {
  static NSMutableDictionary<NSNumber *, UIFont *> *fonts = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{ fonts = [NSMutableDictionary dictionary]; });

  UIFont *font = fonts[@(size)];
  if (font) return font;

  font = [UIFont systemFontOfSize:size weight:UIFontWeightBold];
  UIFontDescriptor *rounded =
      [font.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
  if (rounded) font = [UIFont fontWithDescriptor:rounded size:size];

  fonts[@(size)] = font;
  return font;
}

// The top edge of the filled part.
static CGFloat fillTop(CCUIContinuousSliderView *slider) {
  CGFloat height = CGRectGetHeight(slider.bounds);
  UIView *fill = [slider respondsToSelector:@selector(valueIndicatorClippingView)]
                     ? slider.valueIndicatorClippingView
                     : nil;
  CGFloat top = fill ? CGRectGetMinY(fill.frame) : height * (1 - slider.value);
  return MIN(MAX(top, 0), height);
}

static void setFrame(UIView *view, CGRect frame) {
  if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
}

static UIView *percentClip(UILabel *label, UIColor *color) {
  label.textAlignment = NSTextAlignmentCenter;
  label.adjustsFontSizeToFitWidth = YES;
  label.minimumScaleFactor = .6;
  label.textColor = color;

  UIView *face = [UIView new];
  [face addSubview:label];

  // Touches have to reach the slider itself.
  UIView *clip = [UIView new];
  clip.clipsToBounds = YES;
  clip.userInteractionEnabled = NO;
  [clip addSubview:face];
  return clip;
}

// The percentage drawn twice, white in a clip above the edge of the fill and
// black in one below it. Each label sits in a face the size of the slider, so a
// drag moves the face and leaves the label alone.
@implementation BCCBPercentOverlay {
  UILabel *_lightLabel;
  UILabel *_darkLabel;
  UIView *_lightClip;
  UIView *_darkClip;
  CGFloat _fontSize;
  NSInteger _percent;
}

- (instancetype)init {
  if ((self = [super init])) {
    _lightLabel = [UILabel new];
    _darkLabel = [UILabel new];
    _lightClip = percentClip(_lightLabel, UIColor.whiteColor);
    _darkClip = percentClip(_darkLabel, UIColor.blackColor);
    _percent = -1;
  }
  return self;
}

// This runs on the drag path, so nothing is assigned that has not changed.
- (void)layoutInSlider:(CCUIContinuousSliderView *)slider fontSize:(CGFloat)fontSize {
  CGFloat width = CGRectGetWidth(slider.bounds);
  CGFloat height = CGRectGetHeight(slider.bounds);
  CGFloat top = fillTop(slider);

  if (slider.subviews.lastObject != _lightClip) {
    [slider addSubview:_darkClip];
    [slider addSubview:_lightClip];
  }

  setFrame(_lightClip, CGRectMake(0, 0, width, top));
  setFrame(_darkClip, CGRectMake(0, top, width, height - top));
  setFrame(_lightLabel.superview, CGRectMake(0, 0, width, height));
  setFrame(_darkLabel.superview, CGRectMake(0, -top, width, height));

  CGRect labelFrame = CGRectMake(0, height / 2 - fontSize, width, fontSize * 2);
  setFrame(_lightLabel, labelFrame);
  setFrame(_darkLabel, labelFrame);

  if (fontSize != _fontSize) {
    _fontSize = fontSize;
    _lightLabel.font = _darkLabel.font = percentFont(fontSize);
  }

  NSInteger percent = lroundf(slider.value * 100);

  if (percent != _percent) {
    _percent = percent;
    _lightLabel.text = _darkLabel.text = [NSString stringWithFormat:@"%ld%%", (long)percent];
  }
}

@end

%group DisplayModuleHooks

%hook CCUIDisplayBackgroundViewController
// clang-format off
%property(nonatomic, strong) CCUILabeledRoundButtonViewController *autoLockButton;
%property(nonatomic, strong) CCUILabeledRoundButtonViewController *autoBrightnessButton;
%property(nonatomic, strong) CCUILabeledRoundButtonViewController *whitePointButton;
%property(nonatomic, strong) CCUIContinuousSliderView *whitePointSliderView;
%property(nonatomic, strong) MTMaterialView *whitePointMaterialView;
%property(nonatomic, assign) BOOL reduceWhitePointWasEnabled;
%property(nonatomic, strong) CCUIContinuousSliderView *nightShiftSliderView;
%property(nonatomic, strong) MTMaterialView *nightShiftMaterialView;
%property(nonatomic, assign) BOOL observingStateChanges;
%property(nonatomic, strong) NSNumber *previousMaxInactivity;
// clang-format on
%new
- (NSArray<CCUILabeledRoundButtonViewController *> *)buttons {
  Ivar footerButtonsIvar = class_getInstanceVariable(self.class, "_footerButtons");
  if (footerButtonsIvar) return object_getIvar(self, footerButtonsIvar);
  return ivarValue(self, "_buttons");
}
%new
- (void)setButtons:(NSArray<CCUILabeledRoundButtonViewController *> *)footerButtons {
  if (class_getInstanceVariable(self.class, "_footerButtons")) {
    [self setFooterButtons:footerButtons];
    return;
  }

  Ivar buttonsIvar = class_getInstanceVariable(self.class, "_buttons");
  if (buttonsIvar) object_setIvar(self, buttonsIvar, footerButtons);
}
- (void)viewDidLoad {
  %orig;

  NSBundle *accessibilitySettingsBundle =
      [NSBundle bundleWithPath:@"/System/Library/PreferenceBundles/AccessibilitySettings.bundle"];
  NSBundle *displayAndBrightnessSettingsBundle = [NSBundle
      bundleWithPath:
          @"/System/Library/PrivateFrameworks/Settings/DisplayAndBrightnessSettings.framework"];
  SBUIProudLockIconView *proudLockIconView = [SBUIProudLockIconView alloc];

  CCUICAPackageDescription *lockPackageDescription = [CCUICAPackageDescription
      descriptionForPackageNamed:[proudLockIconView fileNameForCurrentDevice]
                        inBundle:[NSBundle bundleForClass:proudLockIconView.class]];

  self.autoLockButton = [[CCUILabeledRoundButtonViewController alloc]
      initWithGlyphPackageDescription:lockPackageDescription
                       highlightColor:[UIColor systemGreenColor]
                        useLightStyle:NO];
  self.autoLockButton.title = [displayAndBrightnessSettingsBundle localizedStringForKey:@"AUTOLOCK"
                                                                                  value:@"Auto-Lock"
                                                                                  table:@"Display"];
  self.autoLockButton.labelsVisible = YES;
  [self.autoLockButton.button addTarget:self
                                 action:@selector(_autoLockButtonPressed:)
                       forControlEvents:UIControlEventTouchUpInside];

  self.autoBrightnessButton = [[CCUILabeledRoundButtonViewController alloc]
      initWithGlyphPackageDescription:[CCUICAPackageDescription
                                          descriptionForPackageNamed:@"Brightness"
                                                            inBundle:[NSBundle
                                                                         bundleForClass:self.class]]
                       highlightColor:[UIColor systemGreenColor]
                        useLightStyle:NO];

  self.autoBrightnessButton.title =
      [accessibilitySettingsBundle localizedStringForKey:@"AUTO_BRIGHTNESS"
                                                   value:@"Auto-Brightness"
                                                   table:@"DisplayFilterSettings"];
  self.autoBrightnessButton.labelsVisible = YES;
  [self.autoBrightnessButton.button addTarget:self
                                       action:@selector(_autoBrightnessButtonPressed:)
                             forControlEvents:UIControlEventTouchUpInside];

  [self.view addSubview:self.autoLockButton.view];
  [self.view addSubview:self.autoBrightnessButton.view];

  self.whitePointSliderView = [CCUIContinuousSliderView new];
  // 2 marks the sliders this tweak adds, which take their own percentage size.
  self.whitePointSliderView.bccbShowsPercent = @2;
  [self.whitePointSliderView addTarget:self
                                action:@selector(_whitePointSliderEditingDidBegin:)
                      forControlEvents:UIControlEventEditingDidBegin];
  [self.whitePointSliderView addTarget:self
                                action:@selector(_whitePointSliderValueDidChange:)
                      forControlEvents:UIControlEventValueChanged];
  [self.whitePointSliderView addTarget:self
                                action:@selector(_whitePointSliderEditingDidEnd:)
                      forControlEvents:UIControlEventEditingDidEnd];
  self.whitePointMaterialView = [CCUIControlCenterMaterialView _darkMaterialView];
  [self.view addSubview:self.whitePointMaterialView];
  [self.view addSubview:self.whitePointSliderView];

  self.whitePointButton = [[CCUILabeledRoundButtonViewController alloc]
      initWithGlyphImage:[UIImage systemImageNamed:@"sun.haze.fill"]
          highlightColor:[UIColor systemBlueColor]
           useLightStyle:NO];
  self.whitePointButton.title =
      [accessibilitySettingsBundle localizedStringForKey:@"REDUCE_WHITE_POINT"
                                                   value:@"Reduce White Point"
                                                   table:@"Accessibility"];
  self.whitePointButton.labelsVisible = YES;
  [self.whitePointButton.button addTarget:self
                                   action:@selector(_reduceWhitePointButtonPressed:)
                         forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:self.whitePointButton.view];

  NSMutableArray *mutableFooterButtons = [self.buttons mutableCopy];
  [mutableFooterButtons removeObject:self.nightShiftButton];
  [mutableFooterButtons insertObject:self.autoLockButton
                             atIndex:MIN(1, mutableFooterButtons.count)];
  self.buttons = [mutableFooterButtons copy];

  if ([CBClient supportsBlueLightReduction]) {
    self.nightShiftSliderView = [CCUIContinuousSliderView new];
    self.nightShiftSliderView.bccbShowsPercent = @2;
    [self.nightShiftSliderView addTarget:self
                                  action:@selector(_nightShiftSliderValueDidChange:)
                        forControlEvents:UIControlEventValueChanged];
    [self.nightShiftSliderView addTarget:self
                                  action:@selector(_nightShiftSliderEditingDidEnd:)
                        forControlEvents:UIControlEventEditingDidEnd];
    self.nightShiftMaterialView = [CCUIControlCenterMaterialView _darkMaterialView];
    [self.view addSubview:self.nightShiftMaterialView];
    [self.view addSubview:self.nightShiftSliderView];

    [self.view addSubview:self.nightShiftButton.view];
  }
}
- (void)viewWillAppear:(BOOL)animated {
  %orig;
  [self startObservingStateChangesIfNecessary];

  self.whitePointSliderView.value =
      1 - ((MADisplayFilterPrefGetReduceWhitePointIntensity() - .25) / .75);

  if (self.nightShiftSliderView) {
    float blueLightFilterStrength = 0;
    CBClient *client = ivarValue([%c(SBHarmonyController) sharedInstance], "_client");
    [client.blueLightClient getStrength:&blueLightFilterStrength];
    self.nightShiftSliderView.value = blueLightFilterStrength;
  }

  ((CCUICAPackageView *)ivarValue(self, "_packageView")).hidden = YES;

  [self.view setNeedsUpdateConstraints];
}
- (void)updateViewConstraints {
  CGFloat continuousCornerRadius = CCUISliderExpandedModuleContinuousCornerRadius() * .66;
  NSNumber *sliderWidth = @(CCUISliderExpandedContentModuleWidth() * .66);
  NSNumber *sliderHeight = @(CCUISliderExpandedContentModuleHeight() * .66);

  CGFloat heightOffset = -(CCUISliderExpandedContentModuleHeight() / 12);

  self.autoBrightnessButton.buttonContainer.titleLabel.attributedText =
      [[NSAttributedString alloc]
          initWithString:self.autoBrightnessButton.title
              attributes:@{NSParagraphStyleAttributeName : centeredParagraphStyle()}];

  [self.whitePointSliderView mas_remakeConstraints:^(MASConstraintMaker *make) {
    make.width.equalTo(sliderWidth);
    make.height.equalTo(sliderHeight);
    make.centerX.equalTo(self.view).offset(-(CCUISliderExpandedContentModuleWidth() - 7));
    if (CCUILayoutShouldBePortrait(self.view))
      make.centerY.equalTo(self.view);
    else
      make.centerY.equalTo(self.view).offset(CCUISliderExpandedContentModuleHeight() / 6);
  }];
  [self.whitePointMaterialView mas_remakeConstraints:^(MASConstraintMaker *make) {
    make.center.width.height.equalTo(self.whitePointSliderView);
  }];
  [self.whitePointButton.view mas_remakeConstraints:^(MASConstraintMaker *make) {
    make.width.equalTo(self.styleModeButton.view);
    make.centerX.equalTo(self.whitePointSliderView);
    make.bottom.equalTo(self.whitePointSliderView.mas_top).offset(heightOffset);
  }];
  [self.whitePointSliderView setContinuousSliderCornerRadius:continuousCornerRadius];
  self.whitePointMaterialView._continuousCornerRadius = continuousCornerRadius;

  [self.nightShiftSliderView mas_remakeConstraints:^(MASConstraintMaker *make) {
    make.width.equalTo(sliderWidth);
    make.height.equalTo(sliderHeight);
    make.centerX.equalTo(self.view).offset(CCUISliderExpandedContentModuleWidth() - 7);
    if (CCUILayoutShouldBePortrait(self.view))
      make.centerY.equalTo(self.view);
    else
      make.centerY.equalTo(self.view).offset(CCUISliderExpandedContentModuleHeight() / 6);
  }];

  [self.nightShiftMaterialView mas_remakeConstraints:^(MASConstraintMaker *make) {
    make.center.width.height.equalTo(self.nightShiftSliderView);
  }];
  [self.nightShiftButton.view mas_remakeConstraints:^(MASConstraintMaker *make) {
    make.width.equalTo(self.styleModeButton.view);
    make.centerX.equalTo(self.nightShiftSliderView);
    make.bottom.equalTo(self.nightShiftSliderView.mas_top).offset(heightOffset);
  }];
  [self.nightShiftSliderView setContinuousSliderCornerRadius:continuousCornerRadius];
  self.nightShiftMaterialView._continuousCornerRadius = continuousCornerRadius;

  CCUICAPackageView *packageView = ivarValue(self, "_packageView");

  [self.autoBrightnessButton.view mas_remakeConstraints:^(MASConstraintMaker *make) {
    make.width.equalTo(self.styleModeButton.view);
    make.centerX.equalTo(packageView);
    make.centerY.equalTo(packageView);
  }];

  %orig;
}
- (void)_updateState {
  %orig;

  self.autoLockButton.useAlternateBackground = NO;
  CCUIRoundButton *roundAutoLockButton = (CCUIRoundButton *)self.autoLockButton.button;
  roundAutoLockButton.glyphPackageView.scale =
      UIScreen.mainScreen.scale == 2 ? .33
      : [roundAutoLockButton.glyphPackageView.packageDescription.packageURL.lastPathComponent
            hasSuffix:@"d73.ca"]
          ? 2
          : .25;
  BOOL autoLockEnabled =
      maxInactivitySetting([MCProfileConnection sharedConnection]).intValue != INT_MAX;
  self.autoLockButton.enabled = autoLockEnabled;
  self.autoLockButton.subtitle = [self _subtitleForTrueToneEnabled:autoLockEnabled];
  self.autoLockButton.glyphState = autoLockEnabled ? @"Locked" : @"Unlocked";

  self.autoBrightnessButton.useAlternateBackground = NO;
  BOOL autoBrightnessEnabled = _AXSAutoBrightnessEnabled();
  self.autoBrightnessButton.enabled = autoBrightnessEnabled;
  self.autoBrightnessButton.subtitle = [self _subtitleForTrueToneEnabled:autoBrightnessEnabled];

  self.whitePointButton.useAlternateBackground = NO;
  BOOL whitePointEnabled = _AXSReduceWhitePointEnabled();
  self.whitePointButton.enabled = whitePointEnabled;
  self.whitePointButton.subtitle = [self _subtitleForTrueToneEnabled:whitePointEnabled];
}
- (void)setGlyphState:(NSString *)glyphState {
  self.autoBrightnessButton.glyphState = glyphState;
}
- (void)setHeaderGlyphState:(NSString *)glyphState {
  self.autoBrightnessButton.glyphState = glyphState;
}
%new
- (void)startObservingStateChangesIfNecessary {
  if (!self.observingStateChanges) [self startObservingStateChanges];
}
%new
- (void)startObservingStateChanges {
  MCProfileConnection *connection = [MCProfileConnection sharedConnection];
  [self profileConnectionDidReceiveEffectiveSettingsChangedNotification:connection userInfo:nil];
  [connection addObserver:self];
  self.observingStateChanges = YES;
}
%new
- (void)profileConnectionDidReceiveEffectiveSettingsChangedNotification:
            (MCProfileConnection *)connection
                                                               userInfo:(NSDictionary *)userInfo {
  NSNumber *maxInactivity = maxInactivitySetting(connection);
  // A read that comes back empty is not a timeout worth remembering.
  if (maxInactivity && maxInactivity.intValue != INT_MAX)
    self.previousMaxInactivity = maxInactivity;
}
%new
- (void)_whitePointSliderEditingDidBegin:(CCUIContinuousSliderView *)slider {
  self.reduceWhitePointWasEnabled = _AXSReduceWhitePointEnabled();
  _AXSSetReduceWhitePointEnabled(YES);
}
%new
- (void)_whitePointSliderValueDidChange:(CCUIContinuousSliderView *)slider {
  MADisplayFilterPrefSetReduceWhitePointIntensity(
      [@(((1 - slider.value) * .75 + .25)) doubleValue]);
}
%new
- (void)_whitePointSliderEditingDidEnd:(CCUIContinuousSliderView *)slider {
  _AXSSetReduceWhitePointEnabled(self.reduceWhitePointWasEnabled);
}
%new
- (void)_nightShiftSliderValueDidChange:(CCUIContinuousSliderView *)slider {
  CBClient *client = ivarValue([%c(SBHarmonyController) sharedInstance], "_client");
  [client.blueLightClient setStrength:slider.value commit:NO];
}
%new
- (void)_nightShiftSliderEditingDidEnd:(CCUIContinuousSliderView *)slider {
  CBClient *client = ivarValue([%c(SBHarmonyController) sharedInstance], "_client");
  [client.blueLightClient setStrength:slider.value commit:YES];
}
%new
- (void)_toggleAutoLock {
  MCProfileConnection *connection = [MCProfileConnection sharedConnection];
  BOOL autoLockEnabled = maxInactivitySetting(connection).intValue != INT_MAX;
  [connection setValue:autoLockEnabled ? @(INT_MAX) : self.previousMaxInactivity ?: @(30) forSetting:@"maxInactivity"];
  [self _updateState];
}
%new
- (void)_toggleAutoBrightness {
  BOOL autoBrightnessEnabled = _AXSAutoBrightnessEnabled();
  BKSDisplayBrightnessSetAutoBrightnessEnabled(!autoBrightnessEnabled);
  [self _updateState];
}
%new
- (void)_toggleReduceWhitePoint {
  BOOL reduceWhitePointEnabled = _AXSReduceWhitePointEnabled();
  _AXSSetReduceWhitePointEnabled(!reduceWhitePointEnabled);
  [self _updateState];
}
%new
- (void)_autoLockButtonPressed:(id)sender {
  [self _toggleAutoLock];
}
%new
- (void)_autoBrightnessButtonPressed:(id)sender {
  [self _toggleAutoBrightness];
}
%new
- (void)_reduceWhitePointButtonPressed:(id)sender {
  [self _toggleReduceWhitePoint];
}
%end

%end

%group PercentHooks

%hook CCUIContinuousSliderView
// clang-format off
%property(nonatomic, strong) BCCBPercentOverlay *bccbPercentOverlay;
%property(nonatomic, strong) NSNumber *bccbShowsPercent;
// clang-format on
- (void)layoutSubviews {
  %orig;
  [self bccbUpdatePercent];
}
%new
- (void)bccbUpdatePercent {
  NSNumber *showsPercent = self.bccbShowsPercent;

  if (!showsPercent) {
    if (!self.superview) return;
    showsPercent = @(sliderIsInDisplayModule(self));
    self.bccbShowsPercent = showsPercent;
  }
  if (!showsPercent.boolValue) return;

  CGFloat width = CGRectGetWidth(self.bounds);
  if (!width || !CGRectGetHeight(self.bounds)) return;

  BCCBPercentOverlay *overlay = self.bccbPercentOverlay;

  if (!overlay) {
    overlay = [BCCBPercentOverlay new];
    self.bccbPercentOverlay = overlay;
  }

  [overlay layoutInSlider:self fontSize:percentSize(width, showsPercent.intValue == 2)];
}
%end

%end

// Apple's expanded modules close on a swipe up from the bottom once they say
// they may. This one has no module context to say it through, so it goes to
// the collection directly. The container is presented on its own while
// expanded, so its parent is nil and its delegate is the collection.
%group SwipeDismissHooks

%hook CCUIDisplayModuleViewController
- (void)willTransitionToExpandedContentMode:(BOOL)expanded {
  %orig;

  UIViewController *container = self.parentViewController;
  Class containerClass = objc_getClass("CCUIContentModuleContainerViewController");
  if (!containerClass || ![container isKindOfClass:containerClass]) return;

  CCUIContentModuleContainerViewController *moduleContainer =
      (CCUIContentModuleContainerViewController *)container;
  NSString *identifier = moduleContainer.moduleIdentifier;
  id collection = moduleContainer.delegate;
  SEL update = @selector(didUpdateHomeGestureDismissalAllowed:forModuleWithIdentifier:);
  if (![identifier isKindOfClass:NSString.class] || ![collection respondsToSelector:update])
    return;

  [(CCUIModuleCollectionViewController *)collection didUpdateHomeGestureDismissalAllowed:expanded
                                                               forModuleWithIdentifier:identifier];
}
%end

%end

// What DisplayModuleHooks takes for granted. On a firmware that dropped any of it
// they would raise as the module expands.
static BOOL displayModuleIsSupported(void) {
  Class module = objc_getClass("CCUIDisplayBackgroundViewController");
  return class_getInstanceVariable(module, "_packageView") &&
         [module instancesRespondToSelector:@selector(styleModeButton)] &&
         [module instancesRespondToSelector:@selector(nightShiftButton)] &&
         [module instancesRespondToSelector:@selector(_subtitleForTrueToneEnabled:)];
}

static void add_image(const struct mach_header *mh, intptr_t vmaddr_slide) {
  // A second pass over the same bundle would stack the hooks and add every
  // button twice.
  static BOOL hooked = NO;

  Dl_info info;
  if (hooked || !dladdr(mh, &info)) return;
  if (!strcmp(info.dli_fname,
              "/System/Library/ControlCenter/Bundles/DisplayModule.bundle/DisplayModule")) {
    hooked = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
      %init(PercentHooks);
      if (displayModuleIsSupported()) {
        class_addProtocol(%c(CCUIDisplayBackgroundViewController),
                          objc_getProtocol("MCProfileConnectionObserver"));
        %init(DisplayModuleHooks);
      }
      if (objc_getClass("CCUIDisplayModuleViewController")) %init(SwipeDismissHooks);
    });
  }
}

%ctor {
  _dyld_register_func_for_add_image(add_image);
  // This needs to be called at least once before we actually use it...
  BKSDisplayBrightnessSetAutoBrightnessEnabled(_AXSAutoBrightnessEnabled());
}
