import Foundation
let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mt-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let v = VocabularyStore(directory: dir)
v.addMany(["Supabase","Postgres","Tauri","Zustand","route handler","middleware","TypeScript",
           "SQLite","Xcode","SwiftUI","auth","Node.js","Anthropic","omnicrafter","Claude"], origin: .seeded)

var pass = 0, fail = 0
func t(_ label: String, _ input: String, _ want: String) {
    let got = PhraseRepair.apply(to: input, vocabulary: v).text
    if got == want { pass += 1; print("  ok   \(label)") }
    else { fail += 1; print("  FAIL \(label)\n       got:  \(got)\n       want: \(want)") }
}

print("== repairs ==")
// "superbase" is a real English word (chemistry), so the guard declines it by design.
t("recogniser proper-noun guesses",
  "The superbase migration failed on the postker side, so check the Tory build and add a Zustin store to the root handler.",
  "The superbase migration failed on the Postgres side, so check the Tauri build and add a Zustand store to the route handler.")
t("multi-word spans", "the sue pa base migration hit post grease", "the Supabase migration hit Postgres")
t("omni crafter", "the omni crafter repo", "the omnicrafter repo")

print("\n== must NOT be touched (regression guards) ==")
t("common words survive", "please stand by the door and hold the code base note",
  "please stand by the door and hold the code base note")
t("no word swallowing", "post grease side is fine", "Postgres side is fine")
t("ordinary sentence", "the author of that script wrote a route for the other page",
  "the author of that script wrote a route for the other page")
t("sentence-initial capital not a name", "Stand up and walk away now", "Stand up and walk away now")
t("real prose untouched", "I closed the other window and opened a note",
  "I closed the other window and opened a note")

print("\n== one correction teaches it permanently ==")
t("before learning", "the superbase migration", "the superbase migration")
CorrectionLearner.apply(.init(heard: "superbase", corrected: "Supabase"), to: v)
t("after learning",  "the superbase migration", "the Supabase migration")
t("learning didn't over-generalise", "please stand by the door", "please stand by the door")

print("\n\(pass) passed, \(fail) failed")
try? FileManager.default.removeItem(at: dir)
exit(fail == 0 ? 0 : 1)
