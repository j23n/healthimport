#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs the block. Returns nil, or the reason of the Objective-C exception it raised.
/// HealthKit raises these for a type an app can't write, or a unit it can't read, and Swift can't catch them.
NSString *_Nullable HIExceptionReason(void (NS_NOESCAPE ^block)(void));

NS_ASSUME_NONNULL_END
