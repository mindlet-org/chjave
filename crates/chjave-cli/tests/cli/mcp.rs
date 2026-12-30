//! `chjave mcp`: what an assistant cannot do by mistake. What it can is tested
//! in `cli.rs`.

use std::fs;

use serde_json::{Value, json};

use super::common::finish;
use super::{Sandbox, mcp as ask, tool};

fn said(reply: &Value) -> &str {
    reply["result"]["content"][0]["text"].as_str().unwrap()
}

#[test]
fn an_assistant_does_not_share_an_entry_by_moving_it() {
    let Some(sandbox) = Sandbox::with_store() else {
        return;
    };
    sandbox.shared_folder("clients");
    sandbox.add_entry("perso/ovh");
    let entry = json!({ "from": "perso/ovh", "to": "clients/ovh" });
    let mut agreed = entry.clone();
    agreed["share"] = json!(true);

    let refused = &ask(&sandbox, &[tool(1, "move_entry", entry)])[0];
    assert_eq!(refused["result"]["isError"], true);
    assert!(said(refused).contains("Camille"), "{}", said(refused));
    assert!(sandbox.paths().contains(&"perso/ovh".to_string()));

    let replies = ask(
        &sandbox,
        &[
            tool(1, "move_entry", agreed),
            tool(2, "create_entry", json!({ "path": "clients/new" })),
            tool(3, "create_entry", json!({ "path": "perso/new" })),
        ],
    );
    let result = |index: usize| &replies[index]["result"]["structuredContent"];
    let added = result(0)["readers_added"].as_array().unwrap();
    assert!(added[0].as_str().unwrap().contains("Camille"));
    assert_eq!(result(1)["shared_with"].as_array().unwrap().len(), 1);
    assert_eq!(result(2)["shared_with"], json!([]));
}

#[test]
fn an_assistant_does_not_break_an_entry() {
    let Some(sandbox) = Sandbox::with_store() else {
        return;
    };
    sandbox.add_github();
    let key = "-----BEGIN PRIVATE KEY-----\nMIGT\n-----END PRIVATE KEY-----\n";
    fs::write(sandbox.path("key.p8"), key).unwrap();
    let file = sandbox.path("key.p8");
    sandbox.run(&["add", "key", "--from-file", file.to_str().unwrap()]);

    let replies = ask(
        &sandbox,
        &[
            tool(
                1,
                "update_entry",
                json!({ "path": "key", "username": "ada" }),
            ),
            tool(
                2,
                "update_entry",
                json!({ "path": "mindlet/github", "username": "ada\nurl: evil.example" }),
            ),
            tool(
                3,
                "create_entry",
                json!({ "path": "new", "password_length": "40" }),
            ),
        ],
    );
    for reply in &replies {
        assert_eq!(reply["result"]["isError"], true, "{reply}");
    }
    let shown = sandbox.run(&["show", "key", "--field", "all"]);
    assert!(shown.code != 0 || shown.out == key, "{}", shown.out);
    assert!(!sandbox.paths().contains(&"new".to_string()));
}

#[test]
fn a_strange_message_gets_an_answer_and_the_next_one_too() {
    let Some(sandbox) = Sandbox::with_store() else {
        return;
    };
    let mut input = b"\xff\xfe\n\n3\n[]\n".to_vec();
    input
        .extend(br#"[{"jsonrpc":"2.0","id":1,"method":"ping"},{"jsonrpc":"2.0","method":"note"}]"#);
    input.extend(b"\n{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"ping\"}\n");
    let output = finish(sandbox.chjave().arg("mcp"), Some(&input));
    let replies: Vec<Value> = String::from_utf8(output.stdout)
        .unwrap()
        .lines()
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    let codes: Vec<&Value> = replies.iter().map(|it| &it["error"]["code"]).collect();
    assert_eq!(codes[..3], [&json!(-32700), &json!(-32600), &json!(-32600)]);
    assert_eq!(
        replies[3],
        json!([{ "jsonrpc": "2.0", "id": 1, "result": {} }])
    );
    assert_eq!(replies[4]["id"], 2);
}
