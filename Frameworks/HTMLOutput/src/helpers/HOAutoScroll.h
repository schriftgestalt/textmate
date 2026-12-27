#if !defined(GNUSTEP) // WebKit’s WebView, which GNUstep’s WebKit doesn’t have: see OakHTMLOutputView.mm
@interface HOAutoScroll : NSObject
@property (nonatomic) WebFrameView* webFrame;
@end
#endif
