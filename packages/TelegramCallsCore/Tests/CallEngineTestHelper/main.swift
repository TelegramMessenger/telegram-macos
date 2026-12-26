import CallMediaServer
import CallParts
import Foundation

CallMediaServer.run(CommandLine.arguments[0].contains(CallMedia.video.helper.name) ? .video : .audio)
