#pragma once

#include <future>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include "SctpDataChannelProviderInterfaceImpl.h"
#include "StaticThreads.h"
#include "api/environment/environment_factory.h"
#include "group/GroupNetworkManager.h"
#include "modules/rtp_rtcp/source/rtp_packet_received.h"
#include "p2p/base/basic_packet_socket_factory.h"
#include "p2p/base/p2p_transport_channel.h"
#include "p2p/client/basic_port_allocator.h"
#include "p2p/dtls/dtls_transport.h"
#include "pc/dtls_srtp_transport.h"
#include "pc/ice_transport.h"
#include "rtc_base/crypto_random.h"
#include "rtc_base/network.h"
#include "rtc_base/rtc_certificate_generator.h"
#include "rtc_base/thread.h"
#include "third-party/json11.hpp"

class GroupServer {
public:
    GroupServer() : _threads(tgcalls::StaticThreads::getThreads()) {}

    ~GroupServer() {
        network()->BlockingCall([this] {
            for (auto &seat : _seats) {
                seat.second->isClosed = true;
            }
            _seats.clear();
        });
    }

    std::string join(int number, const std::string &payload, bool isControlling) {
        std::string error;
        const auto request = json11::Json::parse(payload, error);
        network()->BlockingCall([&] {
            if (const auto seat = _seats.find(number); seat != _seats.end()) {
                seat->second->isClosed = true;
                _seats.erase(seat);
            }
            _seats[number] = std::make_unique<Seat>(*this, number, request, isControlling);
        });
        for (int attempt = 0; attempt < 300; attempt++) {
            const auto candidates = network()->BlockingCall([&] { return _seats[number]->candidates; });
            if (!candidates.empty()) {
                return network()->BlockingCall([&] { return _seats[number]->response(); });
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
        return {};
    }

    void leave(int number) {
        network()->BlockingCall([&] {
            if (const auto seat = _seats.find(number); seat != _seats.end()) {
                seat->second->isClosed = true;
                _seats.erase(seat);
            }
        });
    }

    int packets(int number) {
        return network()->BlockingCall([&] { return _seats[number]->received; });
    }

private:
    class Transport final : public webrtc::DtlsSrtpTransport {
    public:
        Transport(const webrtc::FieldTrialsView &trials, std::function<void(const webrtc::RtpPacketReceived &)> receive) : DtlsSrtpTransport(true, trials), _receive(std::move(receive)) {}
        void ProcessRtpPacket(const webrtc::RtpPacketReceived &packet, bool) override { _receive(packet); }

    private:
        std::function<void(const webrtc::RtpPacketReceived &)> _receive;
    };

    struct Seat {
        Seat(GroupServer &server, int number, const json11::Json &request, bool isControlling)
            : number(number), environment(webrtc::CreateEnvironment()), certificate(webrtc::RTCCertificateGenerator::GenerateCertificate(webrtc::KeyParams(webrtc::KT_ECDSA), std::nullopt)),
              sockets(server.network()->socketserver()), networks(environment, server.network()->socketserver()), allocator(environment, &networks, &sockets) {
            allocator.set_flags(allocator.flags() | webrtc::PORTALLOCATOR_DISABLE_TCP | webrtc::PORTALLOCATOR_DISABLE_STUN | webrtc::PORTALLOCATOR_DISABLE_RELAY);
            allocator.Initialize();
            allocator.SetConfiguration({}, {}, 0, webrtc::NO_PRUNE, nullptr);

            webrtc::IceTransportInit init(environment);
            init.set_port_allocator(&allocator);
            channel = webrtc::P2PTransportChannel::Create("server", 0, std::move(init));
            channel->SetIceParameters(webrtc::IceParameters(ufrag, password, false));
            channel->SetIceRole(isControlling ? webrtc::ICEROLE_CONTROLLING : webrtc::ICEROLE_CONTROLLED);
            channel->SetRemoteIceMode(webrtc::ICEMODE_FULL);
            channel->SetRemoteIceParameters(webrtc::IceParameters(request["ufrag"].string_value(), request["pwd"].string_value(), false));
            channel->SubscribeCandidateGathered(this, [this](webrtc::IceTransportInternal *, const webrtc::Candidate &candidate) {
                if (candidate.address().family() == AF_INET) {
                    candidates.push_back(candidate);
                }
            });

            dtls = std::make_unique<webrtc::DtlsTransportInternalImpl>(environment, webrtc::make_ref_counted<webrtc::IceTransportWithPointer>(channel.get()), tgcalls::GroupNetworkManager::getDefaulCryptoOptions());
            dtls->SetDtlsRole(webrtc::SSL_CLIENT);
            dtls->SetLocalCertificate(certificate);
            const auto fingerprint = request["fingerprints"][0];
            const auto digest = webrtc::SSLFingerprint::CreateUniqueFromRfc4572(fingerprint["hash"].string_value(), fingerprint["fingerprint"].string_value());
            dtls->SetRemoteParameters(digest->algorithm, digest->digest.data(), digest->digest.size(), std::nullopt);

            srtp = std::make_unique<Transport>(environment.field_trials(), [this, &server](const webrtc::RtpPacketReceived &packet) {
                received++;
                server.forward(this->number, packet.Buffer(), false);
            });
            srtp->SetDtlsTransports(dtls.get(), nullptr);
            srtp->SubscribeRtcpPacketReceived(this, [this, &server](webrtc::CopyOnWriteBuffer packet, std::optional<webrtc::Timestamp>, webrtc::EcnMarking) { server.forward(this->number, packet, true); });
            data = std::make_unique<tgcalls::SctpDataChannelProviderInterfaceImpl>(environment, dtls.get(), false, [this](bool isOpen) {
                if (isOpen) {
                    data->sendDataChannelMessage(R"({"colibriClass":"SenderVideoConstraints","videoConstraints":{"idealHeight":720}})");
                }
            }, [] {}, [](const std::string &) {}, server._threads);
            dtls->SubscribeWritableState(this, [this](webrtc::PacketTransportInternal *transport) {
                if (!isClosed) {
                    data->updateIsConnected(transport->writable());
                }
            });
            channel->MaybeStartGathering();
        }

        ~Seat() {
            isClosed = true;
            dtls->UnsubscribeWritableState(this);
            data.reset();
            srtp.reset();
            dtls.reset();
            channel.reset();
        }

        std::string response() const {
            using json11::Json;
            const auto fingerprint = webrtc::SSLFingerprint::CreateFromCertificate(*certificate);
            Json::array list;
            for (const auto &candidate : candidates) {
                list.push_back(Json::object{
                    {"port", candidate.address().PortAsString()}, {"protocol", candidate.protocol()}, {"network", "0"}, {"generation", "0"}, {"id", candidate.id()}, {"component", "1"},
                    {"foundation", candidate.foundation()}, {"priority", std::to_string(candidate.priority())}, {"ip", candidate.address().ipaddr().ToString()}, {"type", "host"},
                });
            }
            const Json::array feedback = {Json::object{{"type", "goog-remb"}}, Json::object{{"type", "transport-cc"}}, Json::object{{"type", "ccm"}, {"subtype", "fir"}}, Json::object{{"type", "nack"}}, Json::object{{"type", "nack"}, {"subtype", "pli"}}};
            return Json(Json::object{
                {"transport", Json::object{
                    {"ufrag", ufrag}, {"pwd", password}, {"candidates", list},
                    {"fingerprints", Json::array{Json::object{{"hash", fingerprint->algorithm}, {"fingerprint", fingerprint->GetRfc4572Fingerprint()}, {"setup", "active"}}}},
                }},
                {"video", Json::object{
                    {"endpoint", std::to_string(number)},
                    {"payload-types", Json::array{
                        Json::object{{"id", 100}, {"name", "VP8"}, {"clockrate", 90000}, {"rtcp-fbs", feedback}},
                        Json::object{{"id", 101}, {"name", "rtx"}, {"clockrate", 90000}, {"parameters", Json::object{{"apt", "100"}}}},
                    }},
                    {"rtp-hdrexts", Json::array{
                        Json::object{{"id", 2}, {"uri", "http://www.webrtc.org/experiments/rtp-hdrext/abs-send-time"}},
                        Json::object{{"id", 3}, {"uri", "http://www.ietf.org/id/draft-holmer-rmcat-transport-wide-cc-extensions-01"}},
                        Json::object{{"id", 13}, {"uri", "urn:3gpp:video-orientation"}},
                    }},
                }},
            }).dump();
        }

        const int number;
        const std::string ufrag = webrtc::CreateRandomString(webrtc::ICE_UFRAG_LENGTH);
        const std::string password = webrtc::CreateRandomString(webrtc::ICE_PWD_LENGTH);
        const webrtc::Environment environment;
        const webrtc::scoped_refptr<webrtc::RTCCertificate> certificate;
        webrtc::BasicPacketSocketFactory sockets;
        webrtc::BasicNetworkManager networks;
        webrtc::BasicPortAllocator allocator;
        std::unique_ptr<webrtc::P2PTransportChannel> channel;
        std::unique_ptr<webrtc::DtlsTransportInternalImpl> dtls;
        std::unique_ptr<Transport> srtp;
        std::unique_ptr<tgcalls::SctpDataChannelProviderInterfaceImpl> data;
        std::vector<webrtc::Candidate> candidates;
        int received = 0;
        bool isClosed = false;
    };

    webrtc::Thread *network() const { return _threads->getNetworkThread(); }

    void forward(int number, const webrtc::CopyOnWriteBuffer &packet, bool isControl) {
        for (const auto &[other, seat] : _seats) {
            if (other == number || !seat->srtp->IsSrtpActive() || !seat->srtp->IsWritable(false)) {
                continue;
            }
            webrtc::CopyOnWriteBuffer copy(std::span<const uint8_t>(packet.data(), packet.size()), packet.size() + 64);
            if (isControl) {
                seat->srtp->SendRtcpPacket(&copy, {}, webrtc::PF_SRTP_BYPASS);
            } else {
                seat->srtp->SendRtpPacket(&copy, {}, webrtc::PF_SRTP_BYPASS);
            }
        }
    }

    const std::shared_ptr<tgcalls::Threads> _threads;
    std::map<int, std::unique_ptr<Seat>> _seats;
};
