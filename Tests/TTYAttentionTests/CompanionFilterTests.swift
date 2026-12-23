import Foundation
import TTYVT
import Testing

@testable import TTYAttention

private func command(_ line: String, _ output: String? = "", exit: Int32? = 0, serial: Int = 1) -> ShellCommand {
    ShellCommand(
        serial: serial, line: line, directory: nil, started: Date(timeIntervalSince1970: 0),
        finished: Date(timeIntervalSince1970: 1), exitCode: exit, output: output, outputTruncated: false)
}

private let filter = CompanionFilter(home: "/Users/me")

// MARK: - Withheld whole

@Test(arguments: [
    "export GITHUB_TOKEN=abc", "export", "  export X=1", "typeset -x SECRET=1", "typeset -gx A=b",
    "declare -x A=b", "setenv API_KEY 123", "env", "env | grep AWS", "printenv", "printenv HOME", "set",
    "history", "fc -l", "security find-generic-password -s x -w", "security find-internet-password -a me",
    "gh auth token", "gh auth status --show-token", "op read op://vault/item/field", "pass show email",
    "vault read secret/db", "aws configure get aws_secret_access_key", "gcloud auth print-access-token",
    "kubectl get secrets -o yaml", "kubectl get secret db -o json", "heroku auth:token",
    "sudo -E printenv", "time env", "/usr/bin/env", "FOO=1 printenv", "ls && env", "echo $(gh auth token)",
    "x=`printenv`", "docker login -u me", "TOKEN=abc", "A=1 B=2", "ls; PASS=x",
])
func commandsTheRulesNameAreWithheld(_ line: String) {
    #expect(filter.reason(toWithhold: line) != nil, "\(line)")
}

@Test(arguments: [
    "cat .env", "less .env.local", "bat config/.env.production", "head -3 ~/.aws/credentials",
    "cat /Users/me/.aws/config", "cat $HOME/.ssh/id_ed25519", "source .envrc", "cp .netrc /tmp",
    "openssl rsa -in server.key", "cat cert.pem", "docker run --env-file=.env app", "cat < .env",
    "cat ~/.docker/config.json", "kubectl --kubeconfig ~/.kube/config get pods", "cat ~/.git-credentials",
    "jq . credentials.json",
])
func commandsNamingSecretFilesAreWithheld(_ line: String) {
    #expect(filter.reason(toWithhold: line)?.hasPrefix("names a file") == true, "\(line)")
}

@Test(arguments: [
    "echo $GITHUB_TOKEN", "print -r -- ${OPENAI_API_KEY}", "printf '%s' \"$DB_PASSWORD\"",
    "curl -H \"Authorization: Bearer $API_TOKEN\" x", "echo $awsSecretKey", "echo \"$CLIENT_SECRET\"",
])
func printingASecretVariableIsWithheld(_ line: String) {
    #expect(filter.reason(toWithhold: line)?.hasPrefix("expands $") == true, "\(line)")
}

/// Double quotes do not stop a substitution from running.
@Test(arguments: [
    "echo \"$(cat .env)\"", "echo \"$(op read op://v/i)\"", "echo \"`cat .env`\"", "echo \"`printenv`\"",
    "echo \"a $(ls; cat .env) b\"", "echo \"$(cat \"$(ls .env)\")\"", "echo \"$( (cd x); cat .env)\"",
    "echo $(echo \"$(gh auth token)\")", "echo \"$(date)\" \"$(cat .env)\"", "echo \"$(date)\"; cat .env",
    "echo \"$(cat .env", "echo \"${X:-$(cat .env)}\"", "echo \"$(echo ')'; cat .env)\"",
])
func commandsSubstitutedInsideDoubleQuotesAreWithheld(_ line: String) {
    #expect(filter.reason(toWithhold: line) != nil, "\(line)")
}

@Test func aWithheldSubstitutionIsNamedByTheCommandAroundIt() {
    var filter = filter
    let shared = filter.share([command("echo \"$(cat .env)\"", "hunter2")])
    #expect(shared.first?.command.line == "echo")
    #expect(shared.first?.command.output == nil)
}

/// The line is a program's to choose, so its nesting is too.
@Test func deepNestingIsReadWithoutRecursion() {
    let line = "echo " + String(repeating: "\"$(a ", count: 50_000) + "\"$(cat .env"
    let segments = ShellWords.segments(of: line)
    #expect(segments.count == 50_002)
    #expect(segments.first?.first == "echo", "the outermost command comes first")
    #expect(segments.last == ["cat", ".env"])
}

@Test(arguments: [
    "echo \"$(date)\"", "git commit -m \"$(cat message.txt)\"", "echo \"built `date` ok\"", "echo \"$((1 + 2))\"",
    "echo '$(cat .env)'", "echo \"\\$(cat .env)\"", "echo \"\\`printenv\\`\"",
    "ls -la", "git status", "npm test", "echo $PATH", "echo $HOME $PWD", "cat README.md", "make build",
    "NODE_ENV=test npm test", "gh pr list", "git log --author=me", "settings", "envsubst < template",
    "kubectl get pods", "aws s3 ls", "echo $AUTHOR", "echo $KEYBOARD_LAYOUT",
    "ssh -p 22 host", "mkdir -p dir",
])
func ordinaryCommandsAreShared(_ line: String) {
    #expect(filter.reason(toWithhold: line) == nil, "\(line)")
}

/// An option before or between a rule's words does not hide the command.
@Test(arguments: [
    "kubectl -n prod get secret x -o yaml", "kubectl --context=a -n prod get secrets",
    "aws --profile prod configure get aws_secret_access_key", "op --account x read op://v/i/f",
    "gh auth status -t", "gh auth status --hostname github.com --show-token", "gpg --armor --export-secret-keys",
    "sudo -u postgres printenv",
])
func optionsBetweenARulesWordsAreSeenThrough(_ line: String) {
    #expect(filter.reason(toWithhold: line)?.hasPrefix("matches") == true, "\(line)")
}

@Test(arguments: [
    "bash -c 'cat .env'", "sh -c printenv", "zsh -lc \"cat .env\"", "sudo bash -c 'env'", "ssh host 'cat .env'",
    "ssh -p 22 me@host printenv", "ssh host 'bash -c \"cat .env\"'", "eval 'cat .env'", "eval printenv",
    "docker exec -it web printenv", "docker exec web sh -c 'cat .env'", "kubectl exec pod -- env",
    "watch -n 1 'gh auth token'", "bash -c 'export TOKEN=abc'",
])
func commandsHandedToAnotherShellAreWithheld(_ line: String) {
    #expect(filter.reason(toWithhold: line) != nil, "\(line)")
}

@Test(arguments: [
    "cat .e*", "cat .en?", "cat .[e]nv", "cat .en{v,x}", "head ~/.aw*/cred*", "cat .*", "cat ~/.ssh/id*",
    "cat cred*.json",
])
func globsThatCouldNameASecretFileAreWithheld(_ line: String) {
    #expect(filter.reason(toWithhold: line)?.hasPrefix("names a file") == true, "\(line)")
}

@Test(arguments: [
    "kubectl -n prod get pods", "aws --profile prod s3 ls", "gh auth status", "gh pr list --state open",
    "bash -c 'npm test'", "bash build.sh", "ssh host uptime", "ssh host 'ls -la'", "docker history img",
    "kubectl set image deploy/x y=z", "docker exec web ls", "ls *", "ls src/*", "cat *.json", "rm -rf build*",
    "git add Sources/*.swift", "grep '.*error' log.txt", "eval 'ls -la'", "xargs rm", "sudo -u www ls",
])
func theSameShapesWithoutSecretsAreShared(_ line: String) {
    #expect(filter.reason(toWithhold: line) == nil, "\(line)")
}

@Test func commandsNestedPastReadingAreWithheld() {
    var line = "ls"
    for _ in 0..<12 { line = "eval eval " + line }
    #expect(filter.reason(toWithhold: line) != nil)
    // However long, reading it ends.
    let long = String(repeating: "ssh ", count: 2000) + "ls"
    #expect(filter.reason(toWithhold: long) == nil)
}

@Test func passwordsGivenToCurlAndSshpassAreBlanked() {
    #expect(filter.redact("curl -u me:hunter2 https://x", isLine: true) == "curl -u me:[redacted] https://x")
    #expect(filter.redact("curl -s --user 'me:hunter2' x", isLine: true) == "curl -s --user 'me:[redacted]' x")
    #expect(filter.redact("curl -sSu me:hunter2 x", isLine: true) == "curl -sSu me:[redacted] x")
    #expect(filter.redact("sshpass -p hunter2 ssh me@host", isLine: true) == "sshpass -p [redacted] ssh me@host")
    #expect(filter.redact("curl -s http://localhost:8080/a", isLine: true) == "curl -s http://localhost:8080/a")
    #expect(filter.redact("docker run -u 1000:1000 img", isLine: true) == "docker run -u 1000:1000 img")
}

@Test func aLeadingSpaceKeepsACommandPrivateEvenFromItsName() {
    var filter = filter
    let shared = filter.share([command(" curl https://internal/thing", "secret page")])
    #expect(shared.first?.withheld != nil)
    #expect(shared.first?.command.line == "")
    #expect(shared.first?.command.output == nil)
}

@Test func aCommandTheShellDidNotNameIsWithheld() {
    #expect(filter.reason(toWithhold: "") != nil)
}

@Test func aWithheldCommandShowsItsProgramAndExitCodeOnly() {
    var filter = filter
    let shared = filter.share([command("export GITHUB_TOKEN=ghp_abcdefghijklmnopqrstuvwxyz0123", "", exit: 0)])
    let only = shared.first
    #expect(only?.command.line == "export")
    #expect(only?.command.output == nil)
    #expect(only?.command.exitCode == 0)
    #expect(only?.withheld?.contains("export") == true)
}

// MARK: - Remembered

@Test func aValueExportedIsBlankedWhereverItShowsUpLater() {
    var filter = filter
    let shared = filter.share([
        command("export DEPLOY_HOOK=k9Xq2mZpL7", serial: 1),
        command("curl https://hooks.example.com/k9Xq2mZpL7/run", "posted to k9Xq2mZpL7", serial: 2),
    ])
    #expect(shared[1].withheld == nil)
    #expect(shared[1].command.line == "curl https://hooks.example.com/[redacted]/run")
    #expect(shared[1].command.output == "posted to [redacted]")
}

@Test func aTokenAWithheldCommandPrintedIsBlankedEverywhere() {
    var filter = filter
    let token = "q8RtYv2Lm4Nz7Ws1Xp0Kd3"
    let shared = filter.share([
        command("curl -s api.example.com/me", "error for \(token)", serial: 1),
        command("gh auth token", token, serial: 2),
    ])
    #expect(shared[0].command.output == "error for [redacted]")
}

@Test func pathsAndShortValuesAreNotRemembered() {
    var filter = filter
    _ = filter.share([
        command("export JAVA_HOME=/Library/Java/Home EDITOR=nvim PATH=$PATH:/opt/bin"),
        command("printenv HOME", "/Users/me"),
    ])
    #expect(filter.remembered.isEmpty)
    #expect(filter.redact("/Library/Java/Home and /Users/me") == "/Library/Java/Home and /Users/me")
}

@Test func anAssignmentPrefixWithASecretNameIsRememberedAndBlanked() {
    var filter = filter
    let shared = filter.share([command("API_TOKEN=zz81kq3m npm run deploy", "using zz81kq3m")])
    #expect(shared.first?.withheld == nil)
    #expect(shared.first?.command.line == "API_TOKEN=[redacted] npm run deploy")
    #expect(shared.first?.command.output == "using [redacted]")
}

// MARK: - Redacted shapes

@Test(arguments: [
    ("ghp_0123456789abcdefghijABCDEFGHIJ", "[redacted]"),
    ("github_pat_11ABCDEFG0123456789_abcdefghijklmnop", "[redacted]"),
    ("glpat-abcdefghij0123456789", "[redacted]"),
    ("sk-ant-api03-abcdefghijklmnopqrstuvwx", "[redacted]"),
    ("sk-proj-abcdefghijklmnopqrstuvwx", "[redacted]"),
    ("sk_live_abcdefghijklmnop1234", "[redacted]"),
    ("AKIAIOSFODNN7EXAMPLE", "[redacted]"),
    ("xoxb-1234567890-abcdefghij", "[redacted]"),
    ("AIzaSyA-abcdefghijklmnopqrstuvwxyz012345", "[redacted]"),
    ("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U", "[redacted]"),
    ("postgres://app:hunter2pw@db.internal:5432/x", "postgres://app:[redacted]@db.internal:5432/x"),
    ("Authorization: Bearer abc.def.ghi", "Authorization: Bearer [redacted]"),
    ("x-api-key: 12345", "x-api-key: [redacted]"),
    ("DB_PASSWORD=hunter2", "DB_PASSWORD=[redacted]"),
    ("\"apiKey\": \"abc123\"", "\"apiKey\": \"[redacted]\""),
    ("client_secret: s3cr3t", "client_secret: [redacted]"),
    ("--password=hunter2", "--password=[redacted]"),
    ("--token abc", "--token [redacted]"),
])
func knownSecretShapesAreBlanked(_ input: String, _ expected: String) {
    #expect(filter.redact(input) == expected)
}

@Test func aPrivateKeyBlockIsBlankedWhole() {
    let text =
        "before\n-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk\nAAAA\n-----END OPENSSH PRIVATE KEY-----\nafter"
    #expect(filter.redact(text) == "before\n[redacted private key]\nafter")
}

@Test(arguments: [
    "author: Anant", "AUTHOR=me", "keyboard=us", "PWD=/tmp", "monkey=3", "passed: 12 tests",
    "https://example.com/path", "-pthread", "build/key-value-store.o", "time 12:30",
])
func ordinaryTextIsLeftAlone(_ text: String) {
    #expect(filter.redact(text) == text, "\(text)")
}

@Test func dashPIsAPasswordOnlyOnACommandLine() {
    #expect(filter.redact("mysql -u root -phunter2 db", isLine: true) == "mysql -u root -p[redacted] db")
    #expect(filter.redact("cc -pthread main.c") == "cc -pthread main.c")
}

// MARK: - Rules from settings

@Test func settingsLinesAddRulesAndTakeBuiltInsAway() {
    let rules = CompanionRules(
        commandLines: ["terraform output", "-env", "-  set "], fileLines: ["*.tfvars", "-.envrc"])
    #expect(rules.commands.contains("terraform output"))
    #expect(!rules.commands.contains("env"))
    #expect(!rules.commands.contains("set"))
    #expect(rules.files.contains("*.tfvars"))
    #expect(!rules.files.contains(".envrc"))

    let filter = CompanionFilter(rules: rules, home: "/Users/me")
    #expect(filter.reason(toWithhold: "env") == nil)
    #expect(filter.reason(toWithhold: "terraform output -json") != nil)
    #expect(filter.reason(toWithhold: "cat prod.tfvars") != nil)
    #expect(filter.reason(toWithhold: "source .envrc") == nil)
}

@Test func everyBuiltInRuleMatchesWhatItNames() {
    let filter = CompanionFilter(home: "/Users/me")
    for rule in CompanionRules.builtInCommands {
        let line = rule.replacingOccurrences(of: "*", with: "x")
        #expect(filter.reason(toWithhold: line) != nil, "\(rule)")
    }
    for rule in CompanionRules.builtInFiles {
        let path = rule.replacingOccurrences(of: "*", with: "x")
        #expect(filter.reason(toWithhold: "cat \(path)") != nil, "\(rule)")
    }
}

@Test func secretNamesGoByTheirParts() {
    for name in ["GITHUB_TOKEN", "apiKey", "db.password", "AWS_SECRET_ACCESS_KEY", "PASS", "authToken", "KEY"] {
        #expect(CompanionFilter.isSecretName(name), "\(name)")
    }
    for name in ["AUTHOR", "KEYBOARD", "PWD", "PATH", "passed", "MONKEY", "BYPASS_CACHE"] {
        #expect(!CompanionFilter.isSecretName(name), "\(name)")
    }
}
