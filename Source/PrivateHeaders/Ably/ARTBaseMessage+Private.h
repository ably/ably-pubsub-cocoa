@import Foundation;
#import <AblyPubSubDevice/ARTBaseMessage.h>
#import "ARTDataEncoder.h"
#import <AblyPubSubDevice/ARTErrorInfo.h>

NS_ASSUME_NONNULL_BEGIN

@interface ARTBaseMessage ()

@property (nonatomic, readonly) BOOL isIdEmpty;

- (id __nonnull)decodeWithEncoder:(ARTDataEncoder*)encoder error:(NSError *__nullable*__nullable)error;
/// Pass `NO` for `updatesDeltaBase` to decode a message that isn't a channel message, such as a presence message, with the channel's encoder; see `-[ARTDataEncoder decode:encoding:updatesDeltaBase:]`.
- (id __nonnull)decodeWithEncoder:(ARTDataEncoder*)encoder updatesDeltaBase:(BOOL)updatesDeltaBase error:(NSError *__nullable*__nullable)error;
- (id __nonnull)encodeWithEncoder:(ARTDataEncoder*)encoder error:(NSError *__nullable*__nullable)error;

@end

NS_ASSUME_NONNULL_END
