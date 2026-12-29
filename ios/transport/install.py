"""Install the transport in the pinned MtProtoKit tree, leaving manual proxies alone."""


def install(mt, patches, path, replace, copy):
    for name in ("XGRoute.h", "XGWebSocket.h", "XGWebSocket.m"):
        copy(patches / "transport" / name, path(mt + "Sources/" + name))
    replace(mt + "BUILD", '        "CFNetwork",', '        "CFNetwork",\n        "Network",')
    transport = mt + "Sources/MTTcpTransport.m"
    tcp = mt + "Sources/MTTcpConnection.m"
    for file in (transport, tcp):
        replace(file, '#import "MTTcpConnection.h"',
                '#import "MTTcpConnection.h"\n#import "XGWebSocket.h"')
    replace(transport, '#import <MtProtoKit/MTTcpTransport.h>',
            '#import <MtProtoKit/MTTcpTransport.h>\n#import <MtProtoKit/MTProto.h>')
    route = """
@property (nonatomic, strong) XGTransportRoute *xgRoute;
@property (nonatomic) bool xgMedia;"""
    replace(mt + "Sources/MTTcpConnection.h", "@interface MTTcpConnection : NSObject",
            "@class XGTransportRoute;\n@interface MTTcpConnection : NSObject" + route)
    replace(transport, "@interface MTTcpTransportContext : NSObject",
            "@interface MTTcpTransportContext : NSObject" + route)
    replace(transport, "_transportContext = transportContext;", """_transportContext = transportContext;
        transportContext.xgRoute = [[XGTransportRoute alloc] init];
        transportContext.xgMedia = [(id)delegate isKindOfClass:[MTProto class]] && [(MTProto *)(id)delegate media];""")
    replace(transport, "transportContext.connection.delegate = self;", """transportContext.connection.xgRoute = transportContext.xgRoute;
                transportContext.connection.xgMedia = transportContext.xgMedia || scheme.media;
                transportContext.connection.delegate = self;""")

    replace(tcp, "GCDAsyncSocket *socket = _socket;\n    socket.delegate = nil;",
            "id<MTTcpConnectionInterface> socket = _socket;")
    replace(tcp, "[socket disconnect];\n        [resolveDisposable dispose];",
            "[socket resetDelegate];\n        [socket disconnect];\n        [resolveDisposable dispose];")
    replace(tcp, "bool _isWebProxy;", "bool _isWebProxy;\n    bool _xgManualProxy;")
    replace(tcp, "_isWebProxy = context.apiEnvironment.socksProxySettings.webProxy;",
            "_xgManualProxy = true;\n            _isWebProxy = context.apiEnvironment.socksProxySettings.webProxy;")
    sock = "_socket = [[MTGcdAsyncSocketTcpConnectionInterface alloc] initWithDelegate:self delegateQueue:[[MTTcpConnection tcpQueue] nativeQueue]];"
    replace(tcp, sock, sock + """
                    if (!_xgManualProxy && _mtpIp == nil && _socksIp == nil && !_interface.length) {
                        if (!_xgRoute) _xgRoute = [[XGTransportRoute alloc] init];
                        if (!XGUseDirect(&_xgRoute->state)) {
                            _socket = [[XGWebSocket alloc] initWithDelegate:self queue:[[MTTcpConnection tcpQueue] nativeQueue]
                                direct:_socket route:_xgRoute media:_xgMedia];
                        }
                    }""")
    # Keep queued MTProto writes untouched until exactly one carrier connects.
    replace(tcp, "} else if (strongSelf->_socksIp == nil) {", """} else if ([strongSelf->_socket isKindOfClass:[XGWebSocket class]]) {
                        return;
                    } else if (strongSelf->_socksIp == nil) {""")
    ready = """strongSelf->_readyToSendData = true;
                            [strongSelf sendDataIfNeeded];
                            if (strongSelf->_useIntermediateFormat) {
                                [strongSelf requestReadDataWithLength:4 tag:MTTcpReadTagPacketFullLength];
                            } else {
                                [strongSelf requestReadDataWithLength:1 tag:MTTcpReadTagPacketShortLength];
                            }"""
    replace(tcp, ready, "[strongSelf xgStartStream];")
    start = "- (void)connectionInterfaceDidConnect\n{"
    replace(tcp, start, """- (void)xgStartStream {
    if (_closed || _readyToSendData) return;
    _readyToSendData = true;
    [self sendDataIfNeeded];
    if (_useIntermediateFormat) {
        [self requestReadDataWithLength:4 tag:MTTcpReadTagPacketFullLength];
    } else {
        [self requestReadDataWithLength:1 tag:MTTcpReadTagPacketShortLength];
    }
}

""" + start + """
    if (_closed) return;
    if ([_socket isKindOfClass:[XGWebSocket class]]) {
        if (_readyToSendData) return;
        [self xgStartStream];
    }""")
