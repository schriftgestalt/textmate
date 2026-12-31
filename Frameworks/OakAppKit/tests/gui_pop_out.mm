#import <OakAppKit/src/OakPopOutAnimation.h>
#import <test/cocoa.h>
#import <oak/oak.h>

@interface OakMyView : NSView
{
}
@end

@implementation OakMyView
- (BOOL)acceptsFirstResponder { return YES; }

- (void)drawRect:(NSRect)aRect
{
	NSEraseRect(aRect);
}

- (void)mouseDown:(NSEvent*)anEvent
{
	NSRect p = { [self convertPoint:[anEvent locationInWindow] fromView:nil], NSMakeSize(48, 48) };
	OakShowPopOutAnimation(self, p, [NSImage imageNamed:NSImageNameComputer]);
}
@end

#if 0
class PopOutTests : public CxxTest::TestSuite
{
public:
	void test_layout ()
	{
		OakSetupApplicationWithView([[OakMyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 50)], "pop_out");
	}
};
#endif
