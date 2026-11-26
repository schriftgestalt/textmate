#import "FindBar.h"
#import <Find/src/Find.h>
#import <OakTextView/src/OakTextView.h>
#import <ns/src/ns.h>
#import <regexp/src/regexp.h>

@interface CompareMateFindBar () <NSTextFieldDelegate, OakFindServerProtocol>
@property (nonatomic, weak) OakTextView* leftTextView;
@property (nonatomic, weak) OakTextView* rightTextView;
@property (nonatomic) NSTextField* findField;
@property (nonatomic) NSTextField* replaceField;
@property (nonatomic) NSTextField* statusLabel;
@property (nonatomic) NSSegmentedControl* fileControl;
@property (nonatomic) NSButton* regexButton;
@property (nonatomic) NSButton* replaceToggle;
@property (nonatomic) NSGridRow* replaceRow;
@property (nonatomic) find_operation_t findOperation;
@property (nonatomic) find::options_t findOptions;
@end

@implementation CompareMateFindBar
- (instancetype)initWithLeftTextView:(OakTextView*)leftTextView rightTextView:(OakTextView*)rightTextView {
	if(self = [super initWithFrame:NSZeroRect]) {
		_leftTextView = leftTextView;
		_rightTextView = rightTextView;
		self.style = OakBackgroundFillViewStyleHeader;

		_findField = [NSTextField textFieldWithString:@""];
		_findField.placeholderString = @"Find";
		_findField.accessibilityLabel = @"Find";
		_findField.delegate = self;
		[_findField setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
		[_findField.widthAnchor constraintGreaterThanOrEqualToConstant:100].active = YES;

		_replaceField = [NSTextField textFieldWithString:@""];
		_replaceField.placeholderString = @"Replace with";
		_replaceField.accessibilityLabel = @"Replace with";
		_replaceField.delegate = self;
		[_replaceField setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

		_fileControl = [NSSegmentedControl segmentedControlWithLabels:@[ @"Left File", @"Right File" ] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(searchOptionsDidChange:)];
		_fileControl.selectedSegment = 0;
		_fileControl.accessibilityLabel = @"File to search";
		_regexButton = [NSButton checkboxWithTitle:@"Regex" target:self action:@selector(searchOptionsDidChange:)];
		_regexButton.toolTip = @"Regular expression";
		_regexButton.accessibilityLabel = @"Regular expression";
		_replaceToggle = [NSButton checkboxWithTitle:@"Replace" target:self action:@selector(toggleReplace:)];
		_replaceToggle.accessibilityLabel = @"Show replacement controls";

		_statusLabel = [NSTextField labelWithString:@""];
		_statusLabel.textColor = NSColor.secondaryLabelColor;
		_statusLabel.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
		_statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
		[_statusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
		[_statusLabel setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];

		NSButton* previous = [NSButton buttonWithTitle:@"Previous" target:self action:@selector(findPrevious:)];
		NSButton* next = [NSButton buttonWithTitle:@"Next" target:self action:@selector(findNext:)];
		NSButton* done = [NSButton buttonWithTitle:@"Done" target:self action:@selector(dismiss:)];
		NSStackView* findControls = [NSStackView stackViewWithViews:@[ _regexButton, previous, next, _replaceToggle, _statusLabel, done ]];
		findControls.spacing = 6;

		NSButton* replace = [NSButton buttonWithTitle:@"Replace" target:self action:@selector(replace:)];
		NSButton* replaceAll = [NSButton buttonWithTitle:@"Replace All" target:self action:@selector(replaceAll:)];
		NSStackView* replaceControls = [NSStackView stackViewWithViews:@[ replace, replaceAll ]];
		replaceControls.spacing = 6;

		NSGridView* grid = [NSGridView gridViewWithViews:@[
			@[ _fileControl, _findField, findControls ],
			@[ NSGridCell.emptyContentView, _replaceField, replaceControls ],
		]];
		grid.rowSpacing = 4;
		grid.yPlacement = NSGridCellPlacementCenter;
		[grid columnAtIndex:1].xPlacement = NSGridCellPlacementFill;
		_replaceRow = [grid rowAtIndex:1];
		_replaceRow.hidden = YES;

		NSView* divider = OakCreateNSBoxSeparator();
		OakAddAutoLayoutViewsToSuperview(@[ grid, divider ], self);
		[NSLayoutConstraint activateConstraints:@[
			[grid.topAnchor constraintEqualToAnchor:self.topAnchor constant:6],
			[grid.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8],
			[grid.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
			[divider.topAnchor constraintEqualToAnchor:grid.bottomAnchor constant:6],
			[divider.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
			[divider.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
			[divider.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
			[divider.heightAnchor constraintEqualToConstant:1],
		]];
	}
	return self;
}

- (OakTextView*)targetTextView {
	return self.fileControl.selectedSegment == 1 ? self.rightTextView : self.leftTextView;
}

- (void)selectTextView:(OakTextView*)textView {
	if(textView != self.targetTextView) {
		self.fileControl.selectedSegment = textView == self.rightTextView ? 1 : 0;
		[self setStatus:@""];
	}
}

- (void)showReplacing:(BOOL)showReplace {
	if(self.hidden)
		[self setStatus:@""];
	self.hidden = NO;
	self.replaceToggle.state = showReplace ? NSControlStateValueOn : NSControlStateValueOff;
	[self toggleReplace:self.replaceToggle];
	[self.window makeFirstResponder:self.findField];
	[self.findField.currentEditor selectAll:self];
}

- (BOOL)useSelectionForField:(NSTextField*)field {
	NSString* selection = self.targetTextView.accessibilitySelectedText;
	if(!selection.length) {
		NSBeep();
		return NO;
	}

	[field.currentEditor setString:selection];
	field.stringValue = selection;
	[self setStatus:@""];
	return YES;
}

- (void)useSelectionForFind {
	if([self useSelectionForField:self.findField])
		self.regexButton.state = NSControlStateValueOff;
}

- (void)useSelectionForReplace {
	[self useSelectionForField:self.replaceField];
}

- (void)dismiss:(id)sender {
	if(self.dismissHandler)
		self.dismissHandler();
}

- (void)toggleReplace:(id)sender {
	self.replaceRow.hidden = self.replaceToggle.state != NSControlStateValueOn;
}

- (void)searchOptionsDidChange:(id)sender {
	[self setStatus:@""];
}

- (void)controlTextDidChange:(NSNotification*)notification {
	[self setStatus:@""];
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)command {
	if(command == @selector(cancelOperation:)) {
		[self dismiss:control];
		return YES;
	}
	if(command == @selector(insertNewline:)) {
		if(control == self.replaceField)
			[self replace:control];
		else
			[self findBackwards:(NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift) != 0];
		return YES;
	}
	return NO;
}

- (NSString*)findString {
	return self.findField.currentEditor.string ?: self.findField.stringValue;
}

- (NSString*)replaceString {
	return self.replaceField.currentEditor.string ?: self.replaceField.stringValue;
}

- (void)setStatus:(NSString*)status {
	self.statusLabel.stringValue = status;
	self.statusLabel.toolTip = status.length ? status : nil;
	if(status.length && !self.hidden)
		NSAccessibilityPostNotificationWithUserInfo(self, NSAccessibilityAnnouncementRequestedNotification, @{ NSAccessibilityAnnouncementKey: status });
	else if(status.length)
		NSBeep();
}

- (BOOL)prepareSearchWithOptions:(find::options_t)options {
	if(!self.findString.length) {
		[self setStatus:@"Enter text to find"];
		return NO;
	}

	self.findOptions = options;
	if(self.regexButton.state == NSControlStateValueOn) {
		std::string const error = regexp::validate(to_s(self.findString));
		if(error != NULL_STR) {
			[self setStatus:@"Invalid regular expression"];
			self.statusLabel.toolTip = to_ns(error);
			return NO;
		}
		self.findOptions |= find::regular_expression;
	}
	return YES;
}

- (void)findBackwards:(BOOL)backwards {
	if(![self prepareSearchWithOptions:find::wrap_around | (backwards ? find::backwards : find::none)])
		return;

	self.findOperation = kFindOperationFind;
	Find.sharedInstance.findMatches = nil;
	[self.targetTextView performFindOperation:self];
}

- (void)findPrevious:(id)sender { [self findBackwards:YES]; }
- (void)findNext:(id)sender { [self findBackwards:NO]; }

- (void)replace:(id)sender {
	if(![self prepareSearchWithOptions:find::none])
		return;

	OakTextView* textView = self.targetTextView;
	if([textView replaceSelectedMatch:self.findString withString:self.replaceString options:self.findOptions]) {
		[self didReplace:1 occurrencesOf:self.findString with:self.replaceString];
	}
	else {
		[self findBackwards:NO];
	}
}

- (void)replaceAll:(id)sender {
	if(![self prepareSearchWithOptions:find::all_matches])
		return;

	self.findOperation = kFindOperationReplaceAll;
	[self.targetTextView performFindOperation:self];
}

- (void)didFind:(NSUInteger)count occurrencesOf:(NSString*)findString atPosition:(text::pos_t const&)position wrapped:(BOOL)wrapped {
	[self setStatus:count == 0 ? @"No matches" : wrapped && !self.hidden ? @"Search wrapped" : @""];
}

- (void)didReplace:(NSUInteger)count occurrencesOf:(NSString*)findString with:(NSString*)replacement {
	if(count > 0)
		[self.window makeFirstResponder:self.targetTextView];
	[self setStatus:count > 0 ? [NSString localizedStringWithFormat:@"%lu replaced", (unsigned long)count] : @"No matches"];
}
@end
