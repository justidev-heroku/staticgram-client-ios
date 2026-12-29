#import "XGWebSocket.h"
#import <MtProtoKit/MTNetworkUsageManager.h>
#import <Network/Network.h>

@implementation XGTransportRoute
@end

// One instance per MTTcpConnection. The MTProto encoder, handshake and RPC
// lifecycle remain in MtProtoKit. WebSocket message boundaries are arbitrary.
static const NSUInteger XGBufferLimit = 8 * 1024 * 1024;

@interface XGWebSocket () <NSURLSessionWebSocketDelegate>
@end

@implementation XGWebSocket {
    __weak id<MTTcpConnectionInterfaceDelegate> _delegate;
    id<MTTcpConnectionInterface> _direct;
    dispatch_queue_t _queue;
    NSURLSession *_session;
    NSURLSessionWebSocketTask *_task;
    XGTransportRoute *_route;
    XGStream _stream;
    bool _media;
    NSString *_host;
    uint16_t _port;
    NSTimeInterval _timeout;
    MTNetworkUsageManager *_usage;
    nw_path_monitor_t _monitor;
    nw_path_t _path;
    id _foreground;
    uint64_t _probeId;
    NSMutableData *_input;
    XGRead _read;
    bool _draining, _sending;
    NSMutableArray<NSData *> *_pending;
    NSUInteger _queued;
}

- (instancetype)initWithDelegate:(id<MTTcpConnectionInterfaceDelegate>)delegate
                           queue:(dispatch_queue_t)queue
                          direct:(id<MTTcpConnectionInterface>)direct
                           route:(XGTransportRoute *)route
                           media:(bool)media {
    self = [super init];
    if (self) {
        _delegate = delegate;
        _direct = direct;
        _queue = queue;
        _route = route;
        _media = media;
        _input = [NSMutableData data];
        _pending = [NSMutableArray array];
    }
    return self;
}

- (void)setGetLogPrefix:(NSString *(^)())prefix {
    [_direct setGetLogPrefix:prefix];
}

- (void)setUsageCalculationInfo:(MTNetworkUsageCalculationInfo *)info {
    [_direct setUsageCalculationInfo:info];
    _usage = info ? [[MTNetworkUsageManager alloc] initWithInfo:info] : nil;
}

- (MTNetworkUsageManagerInterface)usageInterface {
    return _path && nw_path_uses_interface_type(_path, nw_interface_type_cellular)
        ? MTNetworkUsageManagerInterfaceWWAN : MTNetworkUsageManagerInterfaceOther;
}

- (void)invalidateWebSocket {
    if (_foreground) {
        [[NSNotificationCenter defaultCenter] removeObserver:_foreground];
        _foreground = nil;
    }
    if (_monitor) {
        nw_path_monitor_cancel(_monitor);
        _monitor = nil;
    }
    _task = nil;
    [_session invalidateAndCancel];
    _session = nil;
    [_pending removeAllObjects];
    [_input setLength:0];
}

- (void)disconnect {
    if (_stream.phase == XGDirect) [_direct disconnect];
    _stream.phase = XGClosed;
    [self invalidateWebSocket];
}

- (void)resetDelegate {
    _delegate = nil;
    [_direct resetDelegate];
}

- (void)fallback {
    if (!XGSelect(&_stream, XGDirect)) return;
    [self invalidateWebSocket];
    NSError *error = nil;
    if (![_direct connectToHost:_host onPort:_port viaInterface:nil withTimeout:_timeout error:&error] || error) {
        _stream.phase = XGClosed;
        [_delegate connectionInterfaceDidDisconnectWithError:error ?: [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotConnectToHost userInfo:nil]];
    }
}

- (void)fail:(bool)deadline {
    if (_stream.phase == XGOpening) {
        [self fallback];
    } else if (XGFailed(&_stream, &_route->state, _media, deadline)) {
        [self invalidateWebSocket];
        [_delegate connectionInterfaceDidDisconnectWithError:[NSError errorWithDomain:NSURLErrorDomain
            code:deadline ? NSURLErrorTimedOut : NSURLErrorNetworkConnectionLost userInfo:nil]];
    }
}

- (bool)connectToHost:(NSString *)host onPort:(uint16_t)port viaInterface:(NSString *)interface
          withTimeout:(NSTimeInterval)timeout error:(NSError **)error {
    if (!host.length || !port || interface.length || _session || _stream.phase != XGOpening) return false;
    _host = [host copy];
    _port = port;
    _timeout = timeout;
    NSOperationQueue *callbacks = [[NSOperationQueue alloc] init];
    callbacks.maxConcurrentOperationCount = 1;
    callbacks.underlyingQueue = _queue;
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.HTTPAdditionalHeaders = @{@"Origin": @"https://web.xerogram.me"};
    config.HTTPCookieStorage = nil;
    config.URLCredentialStorage = nil;
    _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:callbacks];
    _task = [_session webSocketTaskWithURL:[NSURL URLWithString:@"wss://web.xerogram.me/apiws"] protocols:@[@"binary"]];
    _task.maximumMessageSize = XGBufferLimit;
    [_task resume];
    __weak XGWebSocket *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3500 * NSEC_PER_MSEC), _queue, ^{
        [weakSelf fallback];
    });
    return true;
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (task == _task) [self fail:false];
}

- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task
    didCloseWithCode:(NSURLSessionWebSocketCloseCode)closeCode reason:(NSData *)reason {
    if (task == _task) [self fail:false];
}

- (void)URLSession:(NSURLSession *)session webSocketTask:(NSURLSessionWebSocketTask *)task
    didOpenWithProtocol:(NSString *)protocol {
    if (task != _task || !XGSelect(&_stream, XGConnected)) return;
    [self observeConnectivity];
    [_delegate connectionInterfaceDidConnect];
    [self receiveNext];
}

- (void)observeConnectivity {
    __weak XGWebSocket *weakSelf = self;
    dispatch_queue_t queue = _queue;
    _foreground = [[NSNotificationCenter defaultCenter] addObserverForName:@"UIApplicationWillEnterForegroundNotification"
        object:nil queue:nil usingBlock:^(NSNotification *note) {
            dispatch_async(queue, ^{ [weakSelf probe]; });
        }];
    _monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(_monitor, queue);
    nw_path_monitor_set_update_handler(_monitor, ^(nw_path_t path) {
        XGWebSocket *socket = weakSelf;
        if (!socket || socket->_stream.phase != XGConnected) return;
        nw_path_t previous = socket->_path;
        socket->_path = path;
        if (previous && nw_path_get_status(path) == nw_path_status_satisfied && !nw_path_is_equal(previous, path)) {
            [socket probe];
        }
    });
    nw_path_monitor_start(_monitor);
}

- (void)probe {
    uint64_t token = ++_probeId;
    if (!XGBeginProbe(&_stream, token)) return;
    __weak XGWebSocket *weakSelf = self;
    dispatch_queue_t queue = _queue;
    [_task sendPingWithPongReceiveHandler:^(NSError *error) {
        dispatch_async(queue, ^{
            XGWebSocket *socket = weakSelf;
            if (socket && XGFinishProbe(&socket->_stream, token) && error) [socket fail:false];
        });
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), queue, ^{
        XGWebSocket *socket = weakSelf;
        if (socket && XGFinishProbe(&socket->_stream, token)) [socket fail:false];
    });
}

- (void)watchForSilence {
    uint64_t token = ++_probeId;
    if (!XGArmSilence(&_stream, token)) return;
    __weak XGWebSocket *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), _queue, ^{
        XGWebSocket *socket = weakSelf;
        if (socket && XGSilenceDue(&socket->_stream, token)) [socket probe];
    });
}

- (void)writeData:(NSData *)data {
    if (_stream.phase == XGDirect) {
        [_direct writeData:data];
        return;
    }
    if (_stream.phase != XGConnected || !data.length) return;
    if (data.length > XGBufferLimit - _queued || _pending.count >= 1024) {
        [self fail:false];
        return;
    }
    if (_media && XGFirstWrite(&_stream)) {
        __weak XGWebSocket *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), _queue, ^{
            [weakSelf fail:true];
        });
    }
    if (!_media) [self watchForSilence];
    _queued += data.length;
    [_pending addObject:[data copy]];
    [self sendNext];
}

- (void)sendNext {
    if (_sending || !_pending.count || !_task) return;
    _sending = true;
    NSData *data = _pending.firstObject;
    __weak XGWebSocket *weakSelf = self;
    dispatch_queue_t queue = _queue;
    [_task sendMessage:[[NSURLSessionWebSocketMessage alloc] initWithData:data] completionHandler:^(NSError *error) {
        dispatch_async(queue, ^{
            XGWebSocket *socket = weakSelf;
            if (!socket || socket->_stream.phase != XGConnected) return;
            if (error) {
                [socket fail:false];
                return;
            }
            [socket->_usage addOutgoingBytes:data.length interface:socket.usageInterface];
            socket->_queued -= data.length;
            [socket->_pending removeObjectAtIndex:0];
            socket->_sending = false;
            [socket sendNext];
        });
    }];
}

- (void)receiveNext {
    __weak XGWebSocket *weakSelf = self;
    dispatch_queue_t queue = _queue;
    [_task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message, NSError *error) {
        dispatch_async(queue, ^{
            XGWebSocket *socket = weakSelf;
            if (!socket || socket->_stream.phase != XGConnected) return;
            NSData *data = message.data;
            if (error || !data || data.length > XGBufferLimit - socket->_input.length) {
                [socket fail:false];
                return;
            }
            if (data.length && XGReceived(&socket->_stream, &socket->_route->state)) {
                [socket->_usage addIncomingBytes:data.length interface:socket.usageInterface];
                [socket->_input appendData:data];
                [socket drain];
            }
            [socket receiveNext];
        });
    }];
}

- (void)readDataToLength:(NSUInteger)length withTimeout:(NSTimeInterval)timeout tag:(long)tag {
    if (_stream.phase == XGDirect) {
        [_direct readDataToLength:length withTimeout:timeout tag:tag];
        return;
    }
    if (_stream.phase != XGConnected) return;
    if (!XGRequest(&_read, length, tag, XGBufferLimit)) {
        [self fail:false];
        return;
    }
    [self drain];
}

// A callback may synchronously request the next header or payload.
- (void)drain {
    if (_draining) return;
    _draining = true;
    NSUInteger offset = 0;
    while (_stream.phase == XGConnected && _read.length) {
        NSUInteger available = _input.length - offset;
        if (available < _read.length) {
            NSUInteger delta = XGPartial(&_read, available);
            if (delta) {
                [self watchForSilence];
                [_delegate connectionInterfaceDidReadPartialDataOfLength:delta tag:_read.tag];
            }
            break;
        }
        NSData *bytes = [_input subdataWithRange:NSMakeRange(offset, _read.length)];
        offset += _read.length;
        long tag = _read.tag;
        _read = (XGRead){0};
        [_delegate connectionInterfaceDidReadData:bytes withTag:tag networkType:self.usageInterface == MTNetworkUsageManagerInterfaceWWAN ? 1 : 0];
    }
    if (offset && _stream.phase == XGConnected) {
        [_input replaceBytesInRange:NSMakeRange(0, offset) withBytes:NULL length:0];
    }
    _draining = false;
}
@end
