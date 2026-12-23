// QA helper: posts a StatDeck QA notification (only honoured when StatDeck runs with -StatDeckQAHooks YES).
//   swift scripts/qa_post.swift navigate compute | menu cpu | appearance dark | sleep | wake
import Foundation
let args = CommandLine.arguments
guard args.count >= 2 else { print("usage: qa_post <navigate|menu|appearance|sleep|wake> [value]"); exit(2) }
DistributedNotificationCenter.default().postNotificationName(Notification.Name("app.statdeck.qa.\(args[1])"),
    object: args.count > 2 ? args[2] : nil, userInfo: nil, deliverImmediately: true)
