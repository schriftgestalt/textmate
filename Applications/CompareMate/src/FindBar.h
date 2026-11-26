#import <OakAppKit/src/OakUIConstructionFunctions.h>

@class OakTextView;

@interface CompareMateFindBar : OakBackgroundFillView
@property (nonatomic, readonly) OakTextView* targetTextView;
@property (nonatomic, copy) void (^dismissHandler)(void);

- (instancetype)initWithLeftTextView:(OakTextView*)leftTextView rightTextView:(OakTextView*)rightTextView;
- (void)selectTextView:(OakTextView*)textView;
- (void)showReplacing:(BOOL)showReplace;
- (void)useSelectionForFind;
- (void)useSelectionForReplace;
- (void)findBackwards:(BOOL)backwards;
@end
