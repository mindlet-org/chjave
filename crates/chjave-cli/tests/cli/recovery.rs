//! `chjave recovery`: codes go in as a site gives them, and come out once.

use std::fs;

use serde_json::json;

use super::{PASSWORD, Sandbox, mcp, tool};

/// As GitHub and Google write their files, together.
const GIVEN: &str =
    "Keep these codes somewhere safe.\n\n1. 1111-aaaa\n2. 2222-bbbb\n3. 3333-cccc\n";

const ENTRY: &str = "mindlet/github";

#[test]
fn a_recovery_code_is_given_once() {
    let Some(sandbox) = Sandbox::with_store() else {
        return;
    };
    sandbox.add_github();
    let today = sandbox
        .isolated("date")
        .arg("+%Y-%m-%d")
        .output()
        .map(|out| String::from_utf8(out.stdout).unwrap().trim().to_string())
        .unwrap();
    let list = || {
        let listed = sandbox.run(&["recovery", "ls", ENTRY, "--reveal", "--json"]);
        listed.json()
    };

    let none = sandbox.run(&["recovery", "use", ENTRY]);
    assert_eq!((none.code, none.out.as_str()), (3, ""));
    assert!(none.err.contains("has no recovery codes"), "{}", none.err);

    // --- in, all at once
    let added = sandbox.run_with_input(&["recovery", "add", ENTRY], GIVEN);
    assert_eq!(added.code, 0, "{}", added.err);
    assert!(
        added.err.contains("3 recovery codes added"),
        "{}",
        added.err
    );
    assert!(!added.err.contains("1111"), "{}", added.err);
    assert_eq!(sandbox.last_message(), "Edit mindlet/github: recovery");
    let again = sandbox.run_with_input(&["recovery", "add", ENTRY], "1111-aaaa\n");
    assert!(again.err.contains("nothing to add"), "{}", again.err);
    let wrong = sandbox.run_with_input(&["recovery", "add", ENTRY], "\n\n");
    assert_eq!(wrong.code, 1);

    // --- seen, without the codes unless asked
    let masked = sandbox.run(&["recovery", "ls", ENTRY, "--json"]);
    assert!(!masked.out.contains("1111"), "{}", masked.out);
    assert_eq!(masked.json()["left"], 3);
    let shown = sandbox.run(&["show", ENTRY, "--json", "--reveal"]);
    assert!(!shown.out.contains("1111"), "{}", shown.out);
    assert_eq!(shown.json()["recovery_left"], 3);
    assert_eq!(shown.json()["password"], PASSWORD);

    // --- out, one after the other
    let first = sandbox.run(&["recovery", "use", ENTRY]);
    assert_eq!((first.code, first.out.as_str()), (0, "1111-aaaa\n"));
    assert!(first.err.contains("2 of 3 codes left"), "{}", first.err);
    let copied = sandbox.run_fr(&["recovery", "use", ENTRY, "3", "-c"]);
    assert_eq!((copied.code, copied.out.as_str()), (0, ""));
    let clipboard = fs::read_to_string(sandbox.path("clipboard")).unwrap();
    assert_eq!(clipboard, "3333-cccc");
    assert!(
        copied.err.contains("1 code restant sur 3"),
        "{}",
        copied.err
    );
    assert_eq!(
        list()["codes"],
        json!([
            { "number": 1, "used": today, "code": "1111-aaaa" },
            { "number": 2, "used": null, "code": "2222-bbbb" },
            { "number": 3, "used": today, "code": "3333-cccc" },
        ])
    );
    // In a pipe, those that still work.
    assert_eq!(sandbox.run(&["recovery", "ls", ENTRY]).out, "2222-bbbb\n");
    let field = sandbox.run(&["show", ENTRY, "--field", "recovery"]);
    assert_eq!(field.out, "2222-bbbb\n");

    let twice = sandbox.run(&["recovery", "use", ENTRY, "1"]);
    assert_eq!((twice.code, twice.out.as_str()), (1, ""));
    assert!(twice.err.contains("was used on"), "{}", twice.err);
    assert_eq!(sandbox.run(&["recovery", "use", ENTRY, "9"]).code, 3);
    assert_eq!(sandbox.run(&["recovery", "undo", ENTRY, "1"]).code, 0);
    assert_eq!(list()["left"], 2);

    // --- a new set takes the place of the old one
    let args = ["recovery", "add", ENTRY, "--replace", "--json"];
    let replaced = sandbox.run_with_input(&args, "4444-dddd 5555-eeee");
    assert_eq!(replaced.json()["added"], 2);
    assert_eq!(replaced.json()["total"], 2);
    assert_eq!(sandbox.run(&["recovery", "use", ENTRY]).out, "4444-dddd\n");

    // --- off
    let asked = sandbox.run(&["recovery", "rm", ENTRY, "--used"]);
    assert_eq!(asked.code, 2, "{}", asked.err);
    let removed = sandbox.run(&["recovery", "rm", ENTRY, "--used", "--yes"]);
    assert_eq!(removed.code, 0, "{}", removed.err);
    assert_eq!(list()["total"], 1);
    sandbox.run(&["recovery", "rm", ENTRY, "--all", "--yes"]);
    assert_eq!(list()["total"], 0);
    // The rest of the entry never moved.
    let password = sandbox.run(&["show", ENTRY, "--field", "password"]);
    assert_eq!(password.out.trim_end(), PASSWORD);
}

#[test]
fn an_option_of_another_action_is_refused() {
    let Some(sandbox) = Sandbox::with_store() else {
        return;
    };
    for args in [
        &["ls", "x", "--clip"][..],
        &["ls", "x", "2"],
        &["use", "x", "--replace"],
        &["undo", "x"],
        &["rm", "x"],
        &["rm", "x", "2", "--all"],
    ] {
        let run = sandbox.run(&[&["recovery"], args].concat());
        assert_eq!(run.code, 2, "{args:?}: {}", run.err);
    }
}

#[test]
fn an_assistant_keeps_recovery_codes_and_never_reads_them() {
    let Some(sandbox) = Sandbox::with_store() else {
        return;
    };
    sandbox.add_github();
    let replies = mcp(
        &sandbox,
        &[
            tool(
                1,
                "update_entry",
                json!({ "path": ENTRY, "add_recovery_codes": GIVEN }),
            ),
            tool(2, "use_recovery_code", json!({ "path": ENTRY })),
            tool(
                3,
                "get_entry",
                json!({ "path": ENTRY, "include_notes": true }),
            ),
            tool(
                4,
                "update_entry",
                json!({ "path": ENTRY, "replace_recovery_codes": true }),
            ),
        ],
    );
    let result = |index: usize| &replies[index]["result"]["structuredContent"];
    assert_eq!(result(0)["changed"], json!(["recovery"]));
    assert_eq!(result(0)["recovery_codes_total"], 3);
    assert_eq!(result(1)["recovery_codes_left"], 2);
    assert_eq!(result(2)["recovery_codes_left"], 2);
    assert_eq!(result(2)["notes"], "");
    assert_eq!(replies[3]["result"]["isError"], true);
    for reply in &replies {
        assert!(!reply.to_string().contains("1111"), "{reply}");
    }
    let clipboard = fs::read_to_string(sandbox.path("clipboard")).unwrap();
    assert_eq!(clipboard, "1111-aaaa");
}

#[test]
fn an_entry_may_hold_recovery_codes_alone() {
    let Some(sandbox) = Sandbox::with_store() else {
        return;
    };
    let phrase =
        "abandon ability able about above absent absorb abstract absurd abuse access accident";
    let file = sandbox.path("phrase.txt");
    fs::write(&file, format!("\nrecovery code: {phrase}\n")).unwrap();
    let added = sandbox.run(&["add", "proton", "--from-file", file.to_str().unwrap()]);
    assert_eq!(added.code, 0, "{}", added.err);

    let copied = sandbox.run(&["show", "proton", "-c"]);
    assert_eq!(copied.code, 1, "{}", copied.err);
    assert!(!sandbox.path("clipboard").exists());
    let used = sandbox.run(&["recovery", "use", "proton"]);
    assert_eq!(used.out.trim_end(), phrase);
    let used = sandbox.run(&["recovery", "use", "proton"]);
    assert!(used.err.contains("were used"), "{}", used.err);
}
