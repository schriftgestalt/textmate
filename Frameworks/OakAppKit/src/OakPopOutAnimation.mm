#import "OakPopOutAnimation.h"
#import <oak/debug.h>

static CGFloat const kExtendWidth   = 4;
static CGFloat const kExtendHeight  = 1;
static CGFloat const kRectXRadius   = 2;
static CGFloat const kRectYRadius   = 2;
static CGFloat const kMaxScale      = 1.3;
static CGFloat const kShadowRadius  = 2;

static double const  kGrowStartTime  = 0.00;
static double const  kGrowFinishTime = 0.10;
static double const  kFadeStartTime  = 0.35;
static double const  kFadeFinishTime = 0.70;

// The pop-out is a view on top of the view it highlights, drawing each step
// of its animation itself: it needs no window of its own, so it stays where
// it belongs and never changes which window is key.
@interface OakPopOutView : NSView
{
	NSRect _popOutRect;
	NSImage* _contentImage;
	NSTimer* _timer;
	NSTimeInterval _startTime;
	BOOL _flipped;
}
- (instancetype)initWithFrame:(NSRect)aRect popOutRect:(NSRect)popOutRect image:(NSImage*)anImage flipped:(BOOL)flipped;
- (void)startAnimation;
- (void)stopAnimation;
@end

static NSMutableSet<OakPopOutView*>* PreviousViews ()
{
	static NSMutableSet<OakPopOutView*>* previousViews = [NSMutableSet set];
	return previousViews;
}

void OakShowPopOutAnimation (NSView* parentView, NSRect popOutRect, NSImage* anImage, BOOL hidePrevious)
{
	if(!parentView || popOutRect.size.width == 0 || popOutRect.size.height == 0)
		return;

	if(hidePrevious)
	{
		for(OakPopOutView* view in [PreviousViews() copy])
			[view stopAnimation];
	}

	popOutRect = NSInsetRect(popOutRect, -kExtendWidth, -kExtendHeight);
	NSRect viewRect = popOutRect;
	CGFloat extraWidth = ceil((kMaxScale - 1) * (popOutRect.size.width + 4 * kShadowRadius)/2) + kShadowRadius;
	CGFloat extraHeight = ceil((kMaxScale - 1) * (popOutRect.size.height + 4 * kShadowRadius)/2) + kShadowRadius;
	viewRect.origin.x -= extraWidth; popOutRect.origin.x = extraWidth;
	viewRect.origin.y -= extraHeight; popOutRect.origin.y = extraHeight;
	viewRect.size.width += 2 * extraWidth;
	viewRect.size.height += 2 * extraHeight;

	[anImage lockFocus];
	[[NSColor blackColor] set];
	NSRectFillUsingOperation((NSRect){ NSZeroPoint, [anImage size] }, NSCompositingOperationSourceAtop);
	[anImage unlockFocus];

	OakPopOutView* aView = [[OakPopOutView alloc] initWithFrame:viewRect popOutRect:popOutRect image:anImage flipped:parentView.isFlipped];
	[parentView addSubview:aView positioned:NSWindowAbove relativeTo:nil];
	[PreviousViews() addObject:aView];
	[aView startAnimation];
}

@implementation OakPopOutView
- (instancetype)initWithFrame:(NSRect)aRect popOutRect:(NSRect)popOutRect image:(NSImage*)anImage flipped:(BOOL)flipped
{
	if(self = [super initWithFrame:aRect])
	{
		_popOutRect   = popOutRect;
		_contentImage = anImage;
		_flipped      = flipped;
	}
	return self;
}

- (BOOL)isFlipped                     { return _flipped; }
- (BOOL)isOpaque                      { return NO; }
- (NSView*)hitTest:(NSPoint)aPoint    { return nil; }
- (BOOL)accessibilityIsIgnored        { return YES; }

- (void)startAnimation
{
	_startTime = NSDate.timeIntervalSinceReferenceDate;
	_timer = [NSTimer timerWithTimeInterval:1.0/60 target:self selector:@selector(step:) userInfo:nil repeats:YES];
	[NSRunLoop.currentRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)stopAnimation
{
	[_timer invalidate];
	_timer = nil;
	[self removeFromSuperview];
	[PreviousViews() removeObject:self];
}

- (void)step:(NSTimer*)aTimer
{
	if(NSDate.timeIntervalSinceReferenceDate - _startTime >= kFadeFinishTime)
			[self stopAnimation];
	else	[self setNeedsDisplay:YES];
}

static CGFloat ease_in (CGFloat t)        { return t * t; }
static CGFloat ease_in_out (CGFloat t)    { return t < 0.5 ? 2 * t * t : 1 - 2 * (1 - t) * (1 - t); }

- (void)drawRect:(NSRect)aRect
{
	double const elapsed = NSDate.timeIntervalSinceReferenceDate - _startTime;

	// Grow to kMaxScale and back during the first tenth of a second.
	double const growHalf = (kGrowFinishTime - kGrowStartTime) / 2;
	double const growTime = elapsed - kGrowStartTime;
	CGFloat scale = 1;
	if(growTime > 0 && growTime < 2 * growHalf)
		scale = 1 + (kMaxScale - 1) * ease_in(growTime < growHalf ? growTime / growHalf : 2 - growTime / growHalf);

	// Then stay a while and fade out.
	CGFloat alpha = 1;
	if(elapsed >= kFadeFinishTime)
		alpha = 0;
	else if(elapsed > kFadeStartTime)
		alpha = 1 - ease_in_out((elapsed - kFadeStartTime) / (kFadeFinishTime - kFadeStartTime));
	if(alpha <= 0)
		return;

	NSRect shapeRect = NSInsetRect(_popOutRect, 0.25, 0.25);
	NSPoint center = NSMakePoint(NSMidX(shapeRect), NSMidY(shapeRect));
	shapeRect.size.width  *= scale;
	shapeRect.size.height *= scale;
	shapeRect.origin = NSMakePoint(center.x - NSWidth(shapeRect)/2, center.y - NSHeight(shapeRect)/2);

	BOOL rectTooSmallToBeRounded = NSWidth(shapeRect) < 2 * kRectXRadius || NSHeight(shapeRect) < 2 * kRectYRadius;
	NSBezierPath* path = rectTooSmallToBeRounded ? [NSBezierPath bezierPathWithRect:shapeRect] : [NSBezierPath bezierPathWithRoundedRect:shapeRect xRadius:kRectXRadius yRadius:kRectYRadius];

	[NSGraphicsContext saveGraphicsState];
	NSShadow* shadow = [[NSShadow alloc] init];
	shadow.shadowColor      = [NSColor colorWithCalibratedWhite:0 alpha:0.25 * alpha];
	shadow.shadowBlurRadius = kShadowRadius;
	shadow.shadowOffset     = NSMakeSize(0, -1);
	[shadow set];
	[[NSColor.yellowColor colorWithAlphaComponent:alpha] setFill];
	[path fill];
	[NSGraphicsContext restoreGraphicsState];

	[[NSColor colorWithCalibratedWhite:0 alpha:0.1 * alpha] setStroke];
	path.lineWidth = 0.5;
	[path stroke];

	NSSize imageSize = _contentImage.size;
	NSRect imageRect = NSMakeRect(center.x - imageSize.width * scale / 2, center.y - imageSize.height * scale / 2, imageSize.width * scale, imageSize.height * scale);
	[_contentImage drawInRect:imageRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:alpha respectFlipped:YES hints:nil];
}

- (void)viewDidMoveToWindow
{
	if(!self.window && _timer)
		[self stopAnimation];
}
@end
