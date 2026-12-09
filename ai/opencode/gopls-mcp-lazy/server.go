package lazy

import (
	"context"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func NewServer(p *Proxy) *mcp.Server {
	s := mcp.NewServer(&mcp.Implementation{Name: "gopls", Version: "lazy"}, nil)
	add(s, p, "go_workspace", "Summarize the Go programming language workspace", struct{}{})
	add(s, p, "go_file_context", "Summarizes a file's cross-file dependencies", struct {
		File string `json:"file" jsonschema:"the absolute path to the file"`
	}{})
	add(s, p, "go_search", `Search for symbols in the Go workspace.

Search for symbols using case-insensitive fuzzy search, which may match all or
part of the fully qualified symbol name. For example, the query 'foo' matches
Go symbols 'Foo', 'fooBar', 'futils.Oboe', 'github.com/foo/bar.Baz'.

Results are limited to 100 symbols.
`, struct {
		Query string `json:"query" jsonschema:"the fuzzy search query to use for matching symbols"`
	}{})
	add(s, p, "go_package_api", "Provides a summary of a Go package API", struct {
		PackagePaths []string `json:"packagePaths" jsonschema:"the go package paths to describe"`
	}{})
	add(s, p, "go_symbol_references", `Provides the locations of references to a (possibly qualified)
package-level Go symbol referenced from the current file.

For example, given arguments {"file": "/path/to/foo.go", "name": "Foo"},
go_symbol_references returns references to the symbol "Foo" declared
in the current package.

Similarly, given arguments {"file": "/path/to/foo.go", "name": "lib.Bar"},
go_symbol_references returns references to the symbol "Bar" in the imported lib
package.

Finally, symbol references supporting querying fields and methods: symbol
"T.M" selects the "M" field or method of the "T" type (or value), and "lib.T.M"
does the same for a symbol in the imported package "lib".
`, struct {
		File   string `json:"file" jsonschema:"the absolute path to the file containing the symbol"`
		Symbol string `json:"symbol" jsonschema:"the symbol or qualified symbol"`
	}{})
	add(s, p, "go_rename_symbol", `Renames a symbol in the Go workspace

For example, given arguments {"file": "/path/to/foo.go", "symbol": "Foo", "new_name": "Bar"},
go_rename_symbol returns the edits necessary to rename the symbol "Foo" (located in the file foo.go) to
"Bar" across the Go workspace.`, struct {
		File    string `json:"file" jsonschema:"the absolute path to the file containing the symbol"`
		Symbol  string `json:"symbol" jsonschema:"the symbol or qualified symbol"`
		NewName string `json:"new_name" jsonschema:"the new name for the symbol"`
	}{})
	add(s, p, "go_diagnostics", `Provides Go workspace diagnostics.

Checks for parse and build errors across the entire Go workspace. If provided,
"files" holds absolute paths for active files, on which additional linting is
performed.
`, struct {
		Files []string `json:"files" jsonschema:"absolute paths to active files, if any"`
	}{})
	add(s, p, "go_vulncheck", `Runs a vulnerability check on the Go workspace.

	The check is performed on a given package pattern within a specified directory.
	If no directory is provided, it defaults to the workspace root.
	If no pattern is provided, it defaults to "./...".`, struct {
		Dir     string `json:"dir" jsonschema:"directory to run the vulnerability check within"`
		Pattern string `json:"pattern" jsonschema:"package pattern to check"`
	}{})
	return s
}

func add[T any](s *mcp.Server, p *Proxy, name, desc string, _ T) {
	mcp.AddTool(s, &mcp.Tool{Name: name, Description: desc}, func(ctx context.Context, req *mcp.CallToolRequest, _ T) (*mcp.CallToolResult, any, error) {
		return p.handle(ctx, req)
	})
}
