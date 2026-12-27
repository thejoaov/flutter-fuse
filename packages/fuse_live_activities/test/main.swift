import Foundation

let end = LiveState.now + 45_000
let request = """
{"id":"tea","title":"Tea","link":"tea://session","data":{},"visible":true,
 "actions":[{"id":"more","label":"+30","delta":30000},{"id":"skip","label":"Skip","delta":0}],
 "last":\(LiveState.now),"idle":600000,"deadline":\(end),"revision":"start","presented":true}
"""
var state = try JSONDecoder().decode(LiveState.self, from: Data(request.utf8))
precondition(state.apply("more", expected: "start"))
precondition(state.deadline == end + 30_000)
precondition(!state.apply("more", expected: "start"))
precondition(abs(state.staleDate!.timeIntervalSince1970 - Double(end + 630_000) / 1000) < 0.01)
let saved = try JSONEncoder().encode(state)
var restored = try JSONDecoder().decode(LiveState.self, from: saved)
precondition(restored.apply("skip", expected: state.revision!))
precondition(restored.deadline == nil && restored.action == "skip")
precondition(!restored.apply("more", expected: restored.revision!))
state.dismissed = true
precondition(!state.apply("more", expected: state.revision!))
state.dismissed = false
state.deadline = LiveState.now - 1
precondition(!state.apply("more", expected: state.revision!))
