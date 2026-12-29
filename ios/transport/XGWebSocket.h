#import <MtProtoKit/MTContext.h>
#import "XGRoute.h"

@interface XGTransportRoute : NSObject {
@public
    XGRoute state;
}
@end

@interface XGWebSocket : NSObject <MTTcpConnectionInterface>
- (instancetype)initWithDelegate:(id<MTTcpConnectionInterfaceDelegate>)delegate
                           queue:(dispatch_queue_t)queue
                          direct:(id<MTTcpConnectionInterface>)direct
                           route:(XGTransportRoute *)route
                           media:(bool)media;
@end
