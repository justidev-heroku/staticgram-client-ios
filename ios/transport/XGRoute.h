#pragma once

#include <stdbool.h>
#include <stdint.h>

// State belongs to one MTTcpTransport, across replacement sockets on its TCP queue.
typedef struct {
    bool retriedMedia;
    bool directNext;
} XGRoute;

typedef enum {
    XGOpening, XGConnected, XGDirect, XGClosed
} XGPhase;

typedef struct {
    XGPhase phase;
    bool sent;
    bool received;
    uint64_t probe;
} XGStream;

static inline bool XGUseDirect(XGRoute *route) {
    bool direct = route->directNext;
    route->directNext = false;
    return direct;
}

// Only the first completion (open, timeout, cancellation) owns the connection.
static inline bool XGSelect(XGStream *stream, XGPhase phase) {
    if (stream->phase != XGOpening) return false;
    stream->phase = phase;
    return true;
}

static inline bool XGFirstWrite(XGStream *stream) {
    if (stream->phase != XGConnected || stream->sent || stream->received) return false;
    stream->sent = true;
    return true;
}

static inline bool XGReceived(XGStream *stream, XGRoute *route) {
    if (stream->phase != XGConnected) return false;
    stream->received = true;
    stream->probe = 0;
    *route = (XGRoute){0};
    return true;
}

// Reconnect through the normal MTProto path. Never replay a buffered RPC here.
static inline bool XGFailed(XGStream *stream, XGRoute *route, bool media, bool deadline) {
    if (stream->phase != XGConnected || (deadline && (!stream->sent || stream->received))) return false;
    if (!stream->received) {
        if (deadline && media && !route->retriedMedia) {
            route->retriedMedia = true;
        } else {
            route->directNext = true;
        }
    }
    stream->phase = XGClosed;
    return true;
}

static inline bool XGBeginProbe(XGStream *stream, uint64_t id) {
    if (stream->phase != XGConnected || stream->probe || !id) return false;
    stream->probe = id;
    return true;
}

static inline bool XGFinishProbe(XGStream *stream, uint64_t id) {
    if (stream->phase != XGConnected || stream->probe != id || !id) return false;
    stream->probe = 0;
    return true;
}

// A read consumes exactly one requested length, possibly across many frames.
#include <stddef.h>
typedef struct {
    size_t length;
    size_t reported;
    long tag;
} XGRead;

static inline bool XGRequest(XGRead *read, size_t length, long tag, size_t limit) {
    if (read->length || !length || length > limit) return false;
    *read = (XGRead){length, 0, tag};
    return true;
}

static inline size_t XGPartial(XGRead *read, size_t available) {
    if (available >= read->length || available <= read->reported) return 0;
    size_t delta = available - read->reported;
    read->reported = available;
    return delta;
}
