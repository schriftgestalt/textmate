@protocol OTVStatusBarDelegate <NSObject>
- (void)showBundleItemSelector:(NSPopUpButton*)popUpButton;
- (void)showSymbolSelector:(NSPopUpButton*)popUpButton;
@end

#if GNUSTEP
// A plain view holding a stack view of the controls: the GNUstep theme shows
// it as a GtkBox of native controls, which GTK lays out.
@interface OTVStatusBar : NSView
#else
@interface OTVStatusBar : NSVisualEffectView
#endif
- (void)showBundlesMenu:(id)sender;
@property (nonatomic) NSString* selectionString;
@property (nonatomic) NSString* grammarName;
@property (nonatomic) NSString* symbolName;
@property (nonatomic) NSString* fileType; // This will update grammarName
@property (nonatomic, getter = isRecordingMacro) BOOL recordingMacro;
@property (nonatomic) BOOL softTabs;
@property (nonatomic) BOOL automaticallyDetectsIndentation;
@property (nonatomic) NSUInteger tabSize;
@property (nonatomic) BOOL canNavigateBack;
@property (nonatomic) BOOL canNavigateForward;

@property (nonatomic, weak) id <OTVStatusBarDelegate> delegate;
@property (nonatomic, weak) id target;
@property (nonatomic, weak) id navigationTarget;
@end
