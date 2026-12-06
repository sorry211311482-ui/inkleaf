#import "TouchTrace.h"
#import <XCTest/XCTest.h>
#import <UIKit/UIKit.h>

// XCTest exposes single-segment drags publicly. Use its event recorder in the UI
// test bundle for a continuous, closed path through the actual touch recognizers.
@interface NSObject (TraceEvents)
- (instancetype)initForTouchAtPoint:(CGPoint)point offset:(NSTimeInterval)offset;
- (void)moveToPoint:(CGPoint)point atOffset:(NSTimeInterval)offset;
- (void)liftUpAtOffset:(NSTimeInterval)offset;
- (instancetype)initWithName:(NSString *)name interfaceOrientation:(UIInterfaceOrientation)orientation;
- (void)addPointerEventPath:(id)path;
- (id)eventSynthesizer;
- (id)synthesizeEvent:(id)event completion:(void (^)(BOOL, NSError *))completion;
@end

BOOL DrawPortraitTrace(const CGPoint *points, NSUInteger count) {
    if (count < 2) return NO;
    id path = [[NSClassFromString(@"XCPointerEventPath") alloc] initForTouchAtPoint:points[0] offset:0];
    id event = [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:@"Trace" interfaceOrientation:UIInterfaceOrientationPortrait];
    if (!path || !event) return NO;
    for (NSUInteger i = 1; i < count; i++) {
        [path moveToPoint:points[i] atOffset:0.18 * i];
    }
    [path liftUpAtOffset:0.18 * count];
    [event addPointerEventPath:path];
    XCTestExpectation *finished = [[XCTestExpectation alloc] initWithDescription:@"Draw continuous trace"];
    __block BOOL succeeded = NO;
    id synthesizer = [XCUIDevice.sharedDevice eventSynthesizer];
    [synthesizer synthesizeEvent:event completion:^(BOOL success, NSError *error) {
        succeeded = success && !error;
        [finished fulfill];
    }];
    return [XCTWaiter waitForExpectations:@[finished] timeout:10] == XCTWaiterResultCompleted && succeeded;
}
