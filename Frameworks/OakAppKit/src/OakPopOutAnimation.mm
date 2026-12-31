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

// The pop-out is a layer-backed view on top of the view it highlights: it
// needs no window of its own, so it stays where it belongs and never
// changes which window is key.
@interface OakPopOutView : NSView <CAAnimationDelegate>
{
	CALayer* imageLayer;
	CAShapeLayer* shapeLayer;
	NSImage* _contentImage;
}
- (instancetype)initWithFrame:(NSRect)aRect popOutRect:(NSRect)popOutRect image:(NSImage*)anImage;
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

	OakPopOutView* aView = [[OakPopOutView alloc] initWithFrame:viewRect popOutRect:popOutRect image:anImage];
	[parentView addSubview:aView positioned:NSWindowAbove relativeTo:nil];
	[PreviousViews() addObject:aView];
	[aView startAnimation];
}

@implementation OakPopOutView
- (instancetype)initWithFrame:(NSRect)aRect popOutRect:(NSRect)popOutRect image:(NSImage*)anImage
{
	if(self = [super initWithFrame:aRect])
	{
		_contentImage = anImage;

		CGPathRef path;
		NSRect shapeRect = popOutRect;
		shapeRect.origin = CGPointZero;
		shapeRect = CGRectInset(shapeRect, 0.25, 0.25);
		BOOL rectTooSmallToBeRounded = NSWidth(shapeRect) < 2 * kRectXRadius || NSHeight(shapeRect) < 2 * kRectYRadius;
		if(rectTooSmallToBeRounded)
				path = CGPathCreateWithRect(shapeRect, NULL);
		else	path = CGPathCreateWithRoundedRect(shapeRect, kRectXRadius, kRectYRadius, NULL);

		[self setWantsLayer:YES];

		shapeLayer = [CAShapeLayer layer];
		shapeLayer.frame = popOutRect;
		shapeLayer.fillColor = [[NSColor yellowColor] CGColor];
		shapeLayer.strokeColor = [[NSColor colorWithCalibratedWhite:0 alpha:0.1] CGColor];
		shapeLayer.lineWidth = 0.5;
		shapeLayer.path = path;
		shapeLayer.shadowOpacity = 0.25;
		shapeLayer.shadowRadius = kShadowRadius;
		shapeLayer.shadowOffset = CGSizeMake(0, -1);
		[self.layer addSublayer:shapeLayer];

		imageLayer = [CALayer layer];
		imageLayer.contents = anImage;
		imageLayer.bounds = CGRectMake(0, 0, anImage.size.width, anImage.size.height);
		imageLayer.position = CGPointMake(CGRectGetMidX(shapeLayer.bounds), CGRectGetMidY(shapeLayer.bounds));
		[shapeLayer addSublayer:imageLayer];

		CFRelease(path);
	}
	return self;
}

- (NSView*)hitTest:(NSPoint)aPoint    { return nil; }
- (BOOL)accessibilityIsIgnored        { return YES; }

- (void)viewDidMoveToWindow
{
	if(!self.window)
	{
		[self stopAnimation];
		return;
	}

	CGFloat scaleFactor = self.window.screen.backingScaleFactor;
	if(scaleFactor)
		imageLayer.contents = [_contentImage layerContentsForContentsScale:scaleFactor];
}

- (void)startAnimation
{
	static CAAnimationGroup* animationGroup; // Animations are copied; we'll reuse one
	static dispatch_once_t onceToken = 0;
	dispatch_once(&onceToken, ^{
		CABasicAnimation* grow = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
		grow.beginTime = kGrowStartTime;
		grow.duration = (kGrowFinishTime-kGrowStartTime)/2;
		grow.fromValue = @1;
		grow.toValue = @(kMaxScale);
		grow.autoreverses = YES;
		grow.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];

		CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
		fade.beginTime = kFadeStartTime;
		fade.duration = kFadeFinishTime-kFadeStartTime;
		fade.fromValue = @1;
		fade.toValue = @0;
		fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];

		animationGroup = [CAAnimationGroup new];
		animationGroup.animations = @[grow, fade];
		animationGroup.duration = kFadeFinishTime;
		animationGroup.fillMode = kCAFillModeForwards;
		animationGroup.removedOnCompletion = NO;
	});

	animationGroup.delegate = self; // Listen for animationDidStop:finished:
	animationGroup.speed = 1;
	[shapeLayer addAnimation:animationGroup forKey:nil];
	animationGroup.delegate = nil;
}

- (void)stopAnimation
{
	[shapeLayer removeAllAnimations]; // Releases the animation which holds a strong reference to its delegate (us)
	[PreviousViews() removeObject:self];
	[self removeFromSuperview];
}

- (void)animationDidStop:(CAAnimation*)theAnimation finished:(BOOL)flag
{
	if(flag)
		[self stopAnimation];
}
@end
