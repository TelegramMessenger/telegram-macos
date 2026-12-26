#pragma once

#include "CallsRemoteAudio.hpp"

namespace calls::audio {

struct Request {
    Operation operation = Operation::reset;
    const uint8_t *bytes = nullptr;
    size_t size = 0;
    size_t requested = 0;
};

struct Answer {
    int count = -1;
    int duration = -1;
    int redundantDuration = -1;
    int speech = 1;
    bool fec = false;
};

class Mailbox {
public:
    virtual ~Mailbox() = default;
    virtual uint64_t startLimit() const { return stallLimitNs; }
    virtual bool ready() const = 0;
    virtual bool failed() const = 0;
    virtual bool answered(uint64_t sequence) const = 0;
    virtual bool faulted(uint64_t sequence) const = 0;
    virtual void submit(uint64_t sequence, const Request &request, const std::optional<Digest> &payload) = 0;
    virtual void wait(uint64_t nanos) = 0;
    virtual Answer answer() const = 0;
    virtual void copySamples(int16_t *samples, int count) const = 0;
};

std::unique_ptr<Transport> makeMailboxTransport(std::unique_ptr<Mailbox> mailbox);

}
