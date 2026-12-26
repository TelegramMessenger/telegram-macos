#include "Mailbox.hpp"
#include "CallsAudioPlayout.hpp"
#include <algorithm>
#include <atomic>

namespace calls::audio {

#if CALLS_REMOTE_AUDIO_LAB
static std::atomic<uint64_t> latePending{0};
uint64_t labLatePending() { return latePending.load(); }
#endif

class MailboxTransport final : public Transport {
public:
    explicit MailboxTransport(std::unique_ptr<Mailbox> mailbox) : mailbox_(std::move(mailbox)) {}
    bool bootstrapped() override { return mailbox_->ready(); }
    bool ready() override { return mailbox_->ready() || mailbox_->failed() || uptime() - created_ >= mailbox_->startLimit(); }
    Result perform(Operation operation, const uint8_t *bytes, size_t size, size_t requested) override {
        if (onMainThread()) return {};
        auto deadline = operationDeadline();
        bool wait = (operation != Operation::inspect && operation != Operation::dredParse) || currentPlayoutDeadline;
        if (operation == Operation::reset) resetPending_ = true;
        if (resetPending_) {
            auto result = exchange({Operation::reset}, deadline, wait);
            if (operation == Operation::reset || !result.connected) return result;
        }
        return exchange({operation, bytes, size, requested}, deadline, wait);
    }
private:
    Result exchange(const Request &request, uint64_t deadline, bool wait) {
        if (request.size > maximumPacketBytes || (request.size && !request.bytes) || !validRequest(uint64_t(request.operation), request.requested)) return {};
        if (mailbox_->failed()) return outstanding_ ? lost() : Result{};
        if (!mailbox_->ready()) return waiting(created_, mailbox_->startLimit());
        if (outstanding_) {
            if (wait) awaitAnswer(deadline);
            if (!mailbox_->answered(sequence_)) {
                if (mailbox_->failed()) return lost();
                auto result = waiting(submittedAt_, stallLimitNs);
                if (result.stalled) result = lost(result);
#if CALLS_REMOTE_AUDIO_LAB
                if (result.pending) ++latePending;
#endif
                return result;
            }
            if (submitted(request)) return readAnswer();
            ++sequence_;
            outstanding_ = false;
        }
        if (uptime() >= deadline) {
            Result result;
            result.pending = true;
            return result;
        }
        submit(request);
        if (wait) awaitAnswer(deadline);
        if (mailbox_->answered(sequence_)) return readAnswer();
        if (mailbox_->failed()) return lost();
        Result result;
        result.pending = true;
        return result;
    }
    static Result waiting(uint64_t since, uint64_t limit) {
        Result result;
        result.pending = uptime() - since < limit;
        result.stalled = !result.pending;
        return result;
    }
    Result lost(Result result = {}) const {
        result.attributed = mailbox_->faulted(sequence_);
        if (result.attributed) result.failedPayload = submittedKey_;
        return result;
    }
    bool submitted(const Request &request) const {
        return submittedOperation_ == request.operation && submittedCount_ == request.requested && submittedBytes_.size() == request.size && std::equal(submittedBytes_.begin(), submittedBytes_.end(), request.bytes);
    }
    void submit(const Request &request) {
        submittedKey_ = request.operation == Operation::dredDecode ? std::nullopt : lastStateKey_;
        if (request.size) submittedKey_ = digest(request.bytes, request.size);
        if (request.operation == Operation::decode || request.operation == Operation::fec) lastStateKey_ = submittedKey_;
        if (request.operation == Operation::reset) {
            lastStateKey_.reset();
            resetPending_ = false;
        }
        submittedOperation_ = request.operation;
        submittedCount_ = request.requested;
        submittedBytes_.assign(request.bytes, request.bytes + request.size);
        submittedAt_ = uptime();
        outstanding_ = true;
        mailbox_->submit(sequence_, request, submittedKey_);
    }
    void awaitAnswer(uint64_t deadline) {
        while (!mailbox_->answered(sequence_) && !mailbox_->failed()) {
            auto current = uptime();
            if (current >= deadline) break;
            mailbox_->wait(deadline - current);
        }
    }
    Result readAnswer() {
        Result result;
        auto answer = mailbox_->answer();
        if (answer.count < -1 || answer.count > int(maximumSamples) || answer.duration < -1 || answer.duration > int(maximumFrames) || answer.redundantDuration < -1 || answer.redundantDuration > int(maximumFrames) || (answer.speech != 1 && answer.speech != 2)) {
            result.attributed = true;
            return result;
        }
        result.connected = true;
        result.count = answer.count;
        result.duration = answer.duration;
        result.redundantDuration = answer.redundantDuration;
        result.fec = answer.fec;
        result.speech = webrtc::AudioDecoder::SpeechType(answer.speech);
        if (answer.count > 0) mailbox_->copySamples(result.pcm.data(), answer.count);
        outstanding_ = false;
        ++sequence_;
        return result;
    }
    std::unique_ptr<Mailbox> mailbox_;
    const uint64_t created_ = uptime();
    uint64_t sequence_ = 1;
    bool outstanding_ = false;
    bool resetPending_ = false;
    Operation submittedOperation_ = Operation::reset;
    size_t submittedCount_ = 0;
    std::vector<uint8_t> submittedBytes_;
    uint64_t submittedAt_ = 0;
    std::optional<Digest> submittedKey_;
    std::optional<Digest> lastStateKey_;
};

std::unique_ptr<Transport> makeMailboxTransport(std::unique_ptr<Mailbox> mailbox) { return std::make_unique<MailboxTransport>(std::move(mailbox)); }

}
