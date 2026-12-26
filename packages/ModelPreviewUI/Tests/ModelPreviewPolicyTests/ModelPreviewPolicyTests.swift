import Foundation
import ModelPreviewPolicy
import Testing

struct ModelPreviewPolicyTests {
    @Test func reservationAndFinishAreSingleUse() throws {
        let admission = ModelPreviewAdmission(maximumRequests: 2, maximumReplyBytes: 5)
        let first = try #require(admission.take())
        let second = try #require(admission.take())
        #expect(admission.take() == nil)
        #expect(!first.reserve(-1))
        #expect(!first.reserve(0))
        #expect(first.reserve(4))
        #expect(!first.reserve(1))
        #expect(!second.reserve(2))
        first.finish()
        first.finish()
        #expect(!first.reserve(1))
        #expect(second.reserve(5))
        let third = try #require(admission.take())
        #expect(admission.take() == nil)
        #expect(!third.reserve(1))
        second.finish()
        #expect(third.reserve(5))
    }

    @Test func abandonedTicketReturnsBothBudgets() {
        let admission = ModelPreviewAdmission(maximumRequests: 1, maximumReplyBytes: 4)
        for _ in 0..<10 {
            #expect(admission.take()?.reserve(4) == true)
        }
    }

    @Test func oneReplyStaysUnderItsLimit() {
        let admission = ModelPreviewAdmission()
        #expect(admission.take()?.reserve(ModelPreviewAdmission.maximumReplyBytesPerRequest + 1) == false)
        #expect(admission.take()?.reserve(ModelPreviewAdmission.maximumReplyBytesPerRequest) == true)
    }
}
