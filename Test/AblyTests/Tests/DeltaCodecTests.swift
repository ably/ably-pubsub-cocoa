import AblyPubSubDevice
import AblyDeltaCodec
import Nimble
import XCTest

// Test all RSL4 message data types
private let testData: [NSObject?] = [
    // String data
    "{ foo: \"bar\", count: 1, status: \"active\" }" as NSString,
    "{ foo: \"bar\", count: 2, status: \"active\" }" as NSString,
    "{ foo: \"bar\", count: 2, status: \"inactive\" }" as NSString,
    // Binary data
    Data(Array(repeating: 0x01, count: 20) + [0x01]) as NSData,
    Data(Array(repeating: 0x01, count: 20) + [0x02]) as NSData,
    Data(Array(repeating: 0x01, count: 20) + [0x03]) as NSData,
    // JSON data
    Array(repeating: "bar", count: 20) + ["bar"] as NSArray,
    Array(repeating: "bar", count: 20) + ["baz"] as NSArray,
    Array(repeating: "bar", count: 20) + ["bar"] as NSArray,
    // nil data
    nil,
]

class DeltaCodecTests: XCTestCase {
    // XCTest invokes this method before executing the first test in the test suite. We use it to ensure that the global variables are initialized at the same moment, and in the same order, as they would have been when we used the Quick testing framework.
    override class var defaultTestSuite: XCTestSuite {
        _ = testData

        return super.defaultTestSuite
    }

    // RTL19
    func parameterizedTest__001__DeltaCodec__decoding__should_decode_vcdiff_encoded_messages(useBinaryProtocol: Bool) throws {
        let test = Test()
        let options = try AblyTests.commonAppSetup(for: test)
        options.useBinaryProtocol = useBinaryProtocol
        let client = AblyTests.newRealtime(options).client
        defer { client.dispose(); client.close() }

        let channelOptions = RealtimeChannelOptions()
        channelOptions.modes = [.subscribe, .publish]
        channelOptions.params = [
            "delta": "vcdiff",
        ]

        let channel = client.channels.get(test.uniqueChannelName(), options: channelOptions)

        waitUntil(timeout: testTimeout) { done in
            channel.attach { error in
                XCTAssertNil(error)
                done()
            }
        }

        guard let transport = client.internal.transport as? TestProxyTransport else {
            fail("TestProxyTransport is not be assigned"); return
        }

        var receivedMessages: [Message] = []
        channel.subscribe { message in
            receivedMessages.append(message)
        }

        // We publish the messages sequentially, waiting for one publish to complete before performing the next. This is to ensure that Realtime uses deltas when sending the message to the subscription (there is a limit of concurrent delta generations and we don't want to exceed it; see https://ably-real-time.slack.com/archives/C07D55B6NLQ/p1754995949137159?thread_ts=1754992828.228879&cid=C07D55B6NLQ)
        func publishTestData(startingFromIndex index: Int, done: @escaping () -> Void) {
            channel.publish(String(index), data: testData[index]) { error in
                if let error {
                    fail("Error publishing message: \(error)")
                    return
                }

                if index + 1 < testData.endIndex {
                    publishTestData(startingFromIndex: index + 1, done: done)
                } else {
                    done()
                }
            }

        }
        waitUntil(timeout: testTimeout) { done in
            publishTestData(startingFromIndex: 0, done: done)
        }

        XCTAssertNil(channel.errorReason)
        expect(receivedMessages).toEventually(haveCount(testData.count))

        for (i, message) in receivedMessages.enumerated() {
            if let name = message.name, let expectedMessageIndex = Int(name) {
                XCTAssertEqual(i, expectedMessageIndex)
                XCTAssertEqual(message.data as? NSObject, testData[expectedMessageIndex])
            } else {
                fail("Received message has an unexpected 'id': \(message)")
            }
        }

        channel.unsubscribe()

        let protocolMessages = transport.protocolMessagesReceived.filter { $0.action == .message }
        let messagesReceivedInProtocolMessages = protocolMessages.reduce([]) { $0 + ($1.messages ?? []) }

        // Check that we did not receive more messages than we sent; this tells us that we successfully decoded the deltas and did not need to perform an RTL18 recovery.
        expect(messagesReceivedInProtocolMessages.count).to(equal(testData.count))

        let messagesEncoding = messagesReceivedInProtocolMessages.map(\.encoding)

        let expectedMessagesEncoding: [String?] = if useBinaryProtocol {
            // String data
            [nil] as [String?] + Array(repeating: "utf-8/vcdiff", count: 2) +
            // Binary data
            Array(repeating: "vcdiff", count: 3) +
            // JSON data
            Array(repeating: "json/utf-8/vcdiff", count: 3) +
            // nil data
            [nil] as [String?]
        } else {
            // String data
            [nil] as [String?] + Array(repeating: "utf-8/vcdiff/base64", count: 2) +
            // Binary data
            Array(repeating: "vcdiff/base64", count: 3) +
            // JSON data
            Array(repeating: "json/utf-8/vcdiff/base64", count: 3) +
            // nil data
            [nil] as [String?]
        }

        expect(messagesEncoding).to(equal(expectedMessagesEncoding))
    }

    func test__001__withBinaryProtocol_DeltaCodec__decoding__should_decode_vcdiff_encoded_messages() throws {
        try parameterizedTest__001__DeltaCodec__decoding__should_decode_vcdiff_encoded_messages(useBinaryProtocol: true)
    }

    func test__001__withoutBinaryProtocol_DeltaCodec__decoding__should_decode_vcdiff_encoded_messages() throws {
        try parameterizedTest__001__DeltaCodec__decoding__should_decode_vcdiff_encoded_messages(useBinaryProtocol: false)
    }

    // RTL20
    func test__002__DeltaCodec__decoding__should_fail_and_recover_when_the_vcdiff_messages_are_out_of_order() throws {
        let test = Test()
        let options = try AblyTests.commonAppSetup(for: test)
        let client = AblyTests.newRealtime(options).client
        defer { client.dispose(); client.close() }
        let channelOptions = RealtimeChannelOptions()
        channelOptions.params = ["delta": "vcdiff"]
        let channel = client.channels.get(test.uniqueChannelName(), options: channelOptions)

        waitUntil(timeout: testTimeout) { done in
            channel.attach { error in
                XCTAssertNil(error)
                done()
            }
        }

        guard let transport = client.internal.transport as? TestProxyTransport else {
            fail("TestProxyTransport is not be assigned"); return
        }

        transport.setBeforeIncomingMessageModifier { protocolMessage in
            if protocolMessage.action == .message,
               let thirdMessage = protocolMessage.messages?.filter({ $0.name == "2" }).first
            {
                thirdMessage.extras = [
                    "delta": [
                        "format": "vcdiff",
                        "from": "foo:1:0",
                    ],
                ]
                transport.setBeforeIncomingMessageModifier(nil)
            }
            return protocolMessage
        }

        var receivedMessages: [Message] = []
        channel.subscribe { message in
            receivedMessages.append(message)
        }

        for (i, data) in testData.enumerated() {
            channel.publish(String(i), data: data)
        }

        waitUntil(timeout: testTimeout) { done in
            let partialDone = AblyTests.splitDone(2, done: done)
            channel.once(.attaching) { stateChange in
                XCTAssertEqual(receivedMessages.count, 2) // third message and onward are discarded
                XCTAssertEqual(stateChange.reason?.code, ErrorCode.unableToDecodeMessage.intValue)
                partialDone()
            }
            channel.once(.attached) { _ in
                partialDone()
            }
        }

        expect(receivedMessages).toEventually(haveCount(testData.count))
    }

    // RTL18
    func test__003__DeltaCodec__decoding__should_recover_when_the_vcdiff_message_decoding_fails() throws {
        let test = Test()
        let options = try AblyTests.commonAppSetup(for: test)
        let client = AblyTests.newRealtime(options).client
        defer { client.dispose(); client.close() }
        let channelOptions = RealtimeChannelOptions()
        channelOptions.params = ["delta": "vcdiff"]
        let channel = client.channels.get(test.uniqueChannelName(), options: channelOptions)

        waitUntil(timeout: testTimeout) { done in
            channel.attach { error in
                XCTAssertNil(error)
                done()
            }
        }

        guard let transport = client.internal.transport as? TestProxyTransport else {
            fail("TestProxyTransport is not be assigned"); return
        }

        transport.setBeforeIncomingMessageModifier { protocolMessage in
            if protocolMessage.action == .message,
               let thirdMessage = protocolMessage.messages?.filter({ $0.name == "2" }).first
            {
                thirdMessage.data = Data() // invalid delta
                transport.setBeforeIncomingMessageModifier(nil)
            }
            return protocolMessage
        }

        var receivedMessages: [Message] = []
        channel.subscribe { message in
            receivedMessages.append(message)
        }

        for (i, data) in testData.enumerated() {
            channel.publish(String(i), data: data)
        }

        waitUntil(timeout: testTimeout) { done in
            let partialDone = AblyTests.splitDone(2, done: done)
            channel.once(.attaching) { stateChange in
                XCTAssertEqual(receivedMessages.count, 2) // third message and onward are discarded
                guard let errorReason = stateChange.reason else {
                    fail("Reason should not be empty"); partialDone(); return
                }
                XCTAssertEqual(errorReason.code, ErrorCode.unableToDecodeMessage.intValue)
                partialDone()
            }
            channel.once(.attached) { _ in
                partialDone()
            }
        }

        expect(receivedMessages).toEventually(haveCount(testData.count))
    }

    // RTL20
    func test__004__DeltaCodec__decoding__should_ignore_delta_metadata_that_is_not_an_object() throws {
        let test = Test()
        let options = try AblyTests.commonAppSetup(for: test)
        let client = AblyTests.newRealtime(options).client
        defer { client.dispose(); client.close() }
        let channelOptions = RealtimeChannelOptions()
        channelOptions.params = ["delta": "vcdiff"]
        let channel = client.channels.get(test.uniqueChannelName(), options: channelOptions)

        waitUntil(timeout: testTimeout) { done in
            channel.attach { error in
                XCTAssertNil(error)
                done()
            }
        }

        guard let transport = client.internal.transport as? TestProxyTransport else {
            fail("TestProxyTransport is not be assigned"); return
        }

        transport.setBeforeIncomingMessageModifier { protocolMessage in
            if protocolMessage.action == .message,
               let thirdMessage = protocolMessage.messages?.filter({ $0.name == "2" }).first
            {
                thirdMessage.extras = ["delta": "invalid"]
                transport.setBeforeIncomingMessageModifier(nil)
            }
            return protocolMessage
        }

        var receivedMessages: [Message] = []
        channel.subscribe { message in
            receivedMessages.append(message)
        }

        for (i, data) in testData.enumerated() {
            channel.publish(String(i), data: data)
        }

        expect(receivedMessages).toEventually(haveCount(testData.count))
        XCTAssertEqual(channel.state, .attached)
        XCTAssertNil(channel.errorReason)
    }

    // RTL19: the base payload is the data of the last message on the channel, so a presence message's or annotation's data mustn't replace it.

    func test__005__DeltaCodec__decoding__should_not_use_presence_data_as_the_delta_base() throws {
        try checkDeltaIsAppliedToLastChannelMessage(afterReceiving: #"{"action":14,"id":"presenceConnection:0","channel":"%@","timestamp":1700000000000,"presence":[{"action":2,"id":"presenceConnection:0:0","clientId":"mary","connectionId":"presenceConnection","data":"presence data"}]}"#) { channel, done in
            channel.presence.subscribe(.enter) { member in
                XCTAssertEqual(member.data as? String, "presence data")
                done()
            }
        }
    }

    func test__006__DeltaCodec__decoding__should_not_use_annotation_data_as_the_delta_base() throws {
        try checkDeltaIsAppliedToLastChannelMessage(afterReceiving: #"{"action":21,"id":"annotationConnection:0","channel":"%@","timestamp":1700000000000,"annotations":[{"action":0,"id":"annotationConnection:0:0","clientId":"mary","type":"reaction:distinct.v1","name":"like","messageSerial":"serial1","data":"annotation data"}]}"#) { channel, done in
            channel.annotations.subscribe { annotation in
                XCTAssertEqual(annotation.data as? String, "annotation data")
                done()
            }
        }
    }

    /// Offline: receives a message, then `protocolMessageJSON` (its `%@` replaced by the channel name), then a delta from the first message, and checks that the delta is applied to the first message's data. `subscribe` subscribes to what `protocolMessageJSON` delivers, calling `done` once it arrives.
    private func checkDeltaIsAppliedToLastChannelMessage(afterReceiving protocolMessageJSON: String, subscribe: @escaping (RealtimeChannel, @escaping () -> Void) -> Void) throws {
        let test = Test()
        let options = try AblyTests.clientOptions(for: test, key: "xxxx:xxxx")
        options.autoConnect = false
        options.useBinaryProtocol = false
        let transportFactory = TestProxyTransportFactory()
        options.testOptions.transportFactory = transportFactory
        transportFactory.networkConnectEvent = { transport, _ in
            (transport as! TestProxyTransport).simulateTransportSuccess()
        }
        let client = PubSubClient(options: options)
        defer { client.dispose(); client.close() }

        waitUntil(timeout: testTimeout) { done in
            client.connection.once(.connected) { _ in
                done()
            }
            client.connect()
        }
        // The connection is faked, so nothing can go over the real WebSocket.
        let transport = try XCTUnwrap(client.internal.transport as? TestProxyTransport)
        transport.ignoreSends = true

        let channelName = test.uniqueChannelName()
        let channelOptions = RealtimeChannelOptions()
        channelOptions.params = ["delta": "vcdiff"]
        let channel = client.channels.get(channelName, options: channelOptions)

        func receive(_ json: String) {
            AblyTests.queue.async {
                _ = transport.receive(with: json.data(using: .utf8)!)
            }
        }

        waitUntil(timeout: testTimeout) { done in
            channel.attach { error in
                XCTAssertNil(error)
                done()
            }
            receive(#"{"action":11,"channel":"\#(channelName)"}"#)
        }

        // A fixture from delta-codec-cocoa's own tests: the delta, applied to `base`, gives `expected`.
        let base = "fhgj fhgj input0 fhgj fhgj"
        let delta = "1sPEAAABGgAQHgAFBAIxIDEgTx8CGgUAEA=="
        let expected = "fhgj fhgj input1 fhgj fhgj 1 O"

        waitUntil(timeout: testTimeout) { done in
            channel.subscribe("m1") { message in
                XCTAssertEqual(message.data as? String, base)
                done()
            }
            receive(#"{"action":15,"id":"m1","channel":"\#(channelName)","timestamp":1700000000000,"messages":[{"id":"m1:0","name":"m1","data":"\#(base)"}]}"#)
        }

        waitUntil(timeout: testTimeout) { done in
            subscribe(channel, done)
            receive(String(format: protocolMessageJSON, channelName))
        }

        waitUntil(timeout: testTimeout) { done in
            // RTL18: a delta that fails to decode makes the channel reattach.
            channel.once(.attaching) { stateChange in
                XCTFail("The delta failed to decode: \(String(describing: stateChange.reason))")
                done()
            }
            channel.subscribe("m2") { message in
                XCTAssertEqual(message.data as? String, expected)
                XCTAssertNil(message.encoding)
                done()
            }
            receive(#"{"action":15,"id":"m2","channel":"\#(channelName)","timestamp":1700000000001,"messages":[{"id":"m2:0","name":"m2","data":"\#(delta)","encoding":"utf-8/vcdiff/base64","extras":{"delta":{"from":"m1:0","format":"vcdiff"}}}]}"#)
        }
        XCTAssertEqual(channel.state, .attached)
    }
}
