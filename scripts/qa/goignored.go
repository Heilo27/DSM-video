package main

import (
	"encoding/json"
	"fmt"
	"go/ast"
	"go/importer"
	"go/parser"
	"go/token"
	"go/types"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
)

type listed struct {
	Dir        string
	ImportPath string
	ForTest    string
	Export     string
	GoFiles    []string
	ImportMap  map[string]string
	Module     *struct{ Main bool }
}

var errorType = types.Universe.Lookup("error").Type().Underlying().(*types.Interface)

func isError(t types.Type) bool {
	return t != nil && t != types.Typ[types.UntypedNil] && types.Implements(t, errorType)
}

func returnsError(info *types.Info, call *ast.CallExpr) bool {
	if info.Types[call.Fun].IsType() {
		return false
	}
	switch t := info.TypeOf(call).(type) {
	case *types.Tuple:
		for i := range t.Len() {
			if isError(t.At(i).Type()) {
				return true
			}
		}
		return false
	default:
		return isError(t)
	}
}

var infallibleCalls = map[string]bool{
	"fmt.Print": true, "fmt.Printf": true, "fmt.Println": true,
	"(*bytes.Buffer).Write": true, "(*bytes.Buffer).WriteByte": true,
	"(*bytes.Buffer).WriteRune": true, "(*bytes.Buffer).WriteString": true,
	"(*strings.Builder).Write": true, "(*strings.Builder).WriteByte": true,
	"(*strings.Builder).WriteRune": true, "(*strings.Builder).WriteString": true,
}

var writerCalls = map[string]bool{"fmt.Fprint": true, "fmt.Fprintf": true, "fmt.Fprintln": true}

var safeWriters = map[string]bool{"*strings.Builder": true, "*bytes.Buffer": true, "net/http.ResponseWriter": true}

var readOpeners = map[string]bool{
	"os.Open": true, "(*os.Root).Open": true, "archive/zip.OpenReader": true, "(*archive/zip.File).Open": true,
	"compress/gzip.NewReader": true, "compress/zlib.NewReader": true,
	"(*database/sql.DB).Query": true, "(*database/sql.DB).QueryContext": true,
	"(*database/sql.Tx).Query": true, "(*database/sql.Tx).QueryContext": true,
	"(*database/sql.Conn).QueryContext": true,
	"(*database/sql.Stmt).Query":        true, "(*database/sql.Stmt).QueryContext": true,
}

func calledFunction(info *types.Info, call *ast.CallExpr) (*types.Func, bool) {
	var name *ast.Ident
	switch fun := ast.Unparen(call.Fun).(type) {
	case *ast.SelectorExpr:
		name = fun.Sel
	case *ast.Ident:
		name = fun
	default:
		return nil, false
	}
	fn, ok := info.Uses[name].(*types.Func)
	return fn, ok
}

func safeWriter(info *types.Info, writer ast.Expr) bool {
	if sel, ok := ast.Unparen(writer).(*ast.SelectorExpr); ok {
		if v, ok := info.Uses[sel.Sel].(*types.Var); ok && v.Pkg() != nil && v.Pkg().Path() == "os" {
			return v.Name() == "Stdout" || v.Name() == "Stderr"
		}
	}
	t := info.TypeOf(writer)
	return t != nil && safeWriters[t.String()]
}

func cannotFail(info *types.Info, call *ast.CallExpr) bool {
	sel, ok := ast.Unparen(call.Fun).(*ast.SelectorExpr)
	if !ok {
		return false
	}
	if receiver := info.TypeOf(sel.X); receiver != nil && strings.HasPrefix(receiver.String(), "hash.") {
		return sel.Sel.Name == "Write"
	}
	fn, ok := calledFunction(info, call)
	if !ok {
		return false
	}
	if writerCalls[fn.FullName()] {
		return len(call.Args) > 0 && safeWriter(info, call.Args[0])
	}
	return infallibleCalls[fn.FullName()]
}

func opensForReading(info *types.Info, value ast.Expr) bool {
	call, ok := ast.Unparen(value).(*ast.CallExpr)
	if !ok {
		return false
	}
	fn, ok := calledFunction(info, call)
	if !ok {
		return false
	}
	if fn.FullName() == "os.OpenFile" && len(call.Args) > 1 {
		flag := info.Types[call.Args[1]].Value
		return flag != nil && flag.String() == "0"
	}
	return readOpeners[fn.FullName()]
}

func readHandles(info *types.Info, files []*ast.File) map[types.Object]bool {
	handles := map[types.Object]bool{}
	record := func(target ast.Expr, value ast.Expr) {
		name, ok := target.(*ast.Ident)
		if !ok {
			return
		}
		object := info.Defs[name]
		if object == nil {
			object = info.Uses[name]
		}
		if object == nil || isError(object.Type()) {
			return
		}
		reading, seen := handles[object]
		handles[object] = opensForReading(info, value) && (reading || !seen)
	}
	visit := func(node ast.Node) bool {
		switch n := node.(type) {
		case *ast.AssignStmt:
			for i, target := range n.Lhs {
				record(target, n.Rhs[min(i, len(n.Rhs)-1)])
			}
		case *ast.ValueSpec:
			for i, name := range n.Names {
				if len(n.Values) > 0 {
					record(name, n.Values[min(i, len(n.Values)-1)])
				}
			}
		}
		return true
	}
	for _, file := range files {
		ast.Inspect(file, visit)
	}
	return handles
}

func messageBody(info *types.Info, handle ast.Expr) bool {
	sel, ok := ast.Unparen(handle).(*ast.SelectorExpr)
	if !ok || sel.Sel.Name != "Body" {
		return false
	}
	owner := info.TypeOf(sel.X)
	return owner != nil && (owner.String() == "*net/http.Response" || owner.String() == "*net/http.Request")
}

func deferredCleanup(info *types.Info, call *ast.CallExpr, handles map[types.Object]bool) bool {
	sel, ok := ast.Unparen(call.Fun).(*ast.SelectorExpr)
	if !ok {
		return false
	}
	if sel.Sel.Name == "Rollback" {
		return true
	}
	if sel.Sel.Name != "Close" {
		return false
	}
	if name, ok := ast.Unparen(sel.X).(*ast.Ident); ok {
		return handles[info.Uses[name]]
	}
	return messageBody(info, sel.X)
}

func blankedErrors(info *types.Info, lhs []ast.Expr, rhs []ast.Expr) []token.Pos {
	var found []token.Pos
	for i, target := range lhs {
		name, ok := target.(*ast.Ident)
		if !ok || name.Name != "_" {
			continue
		}
		if len(lhs) == len(rhs) {
			value := ast.Unparen(rhs[i])
			if call, isCall := value.(*ast.CallExpr); isCall && (info.Types[call.Fun].IsType() || cannotFail(info, call)) {
				continue
			}
			if isError(info.TypeOf(value)) {
				found = append(found, target.Pos())
			}
			continue
		}
		call, isCall := ast.Unparen(rhs[0]).(*ast.CallExpr)
		if !isCall || cannotFail(info, call) {
			continue
		}
		if tuple, isTuple := info.TypeOf(call).(*types.Tuple); isTuple && i < tuple.Len() && isError(tuple.At(i).Type()) {
			found = append(found, target.Pos())
		}
	}
	return found
}

func inspect(info *types.Info, file *ast.File, handles map[types.Object]bool, report func(token.Pos, string)) {
	dropped := func(call *ast.CallExpr, rule string) {
		if returnsError(info, call) && !cannotFail(info, call) {
			report(call.Pos(), rule)
		}
	}
	ast.Inspect(file, func(node ast.Node) bool {
		switch n := node.(type) {
		case *ast.ExprStmt:
			if call, ok := ast.Unparen(n.X).(*ast.CallExpr); ok {
				dropped(call, "ignored_error_call")
			}
		case *ast.GoStmt:
			dropped(n.Call, "ignored_error_go")
		case *ast.DeferStmt:
			if !deferredCleanup(info, n.Call, handles) {
				dropped(n.Call, "ignored_error_defer")
			}
		case *ast.AssignStmt:
			for _, pos := range blankedErrors(info, n.Lhs, n.Rhs) {
				report(pos, "ignored_error_blank")
			}
		case *ast.ValueSpec:
			if len(n.Values) == 0 || n.Type != nil {
				return true
			}
			names := make([]ast.Expr, len(n.Names))
			for i, name := range n.Names {
				names[i] = name
			}
			for _, pos := range blankedErrors(info, names, n.Values) {
				report(pos, "ignored_error_blank")
			}
		}
		return true
	})
}

func run() error {
	cmd := exec.Command("go", "list", "-export", "-deps", "-test", "-json=Dir,ImportPath,ForTest,Export,GoFiles,ImportMap,Module", "./...")
	cmd.Stderr = os.Stderr
	out, err := cmd.Output()
	if err != nil {
		return fmt.Errorf("go list: %w", err)
	}
	all := map[string]listed{}
	decoder := json.NewDecoder(strings.NewReader(string(out)))
	for {
		var pkg listed
		if err := decoder.Decode(&pkg); err == io.EOF {
			break
		} else if err != nil {
			return fmt.Errorf("decode go list: %w", err)
		}
		all[pkg.ImportPath] = pkg
	}
	root, err := os.Getwd()
	if err != nil {
		return fmt.Errorf("working directory: %w", err)
	}
	findings := map[string]bool{}
	checked := 0
	for id, pkg := range all {
		if pkg.Module == nil || !pkg.Module.Main || strings.HasSuffix(id, ".test") {
			continue
		}
		if _, hasTestVariant := all[id+" ["+id+".test]"]; hasTestVariant {
			continue
		}
		fset := token.NewFileSet()
		var files []*ast.File
		for _, name := range pkg.GoFiles {
			path := name
			if !filepath.IsAbs(path) {
				path = filepath.Join(pkg.Dir, name)
			}
			file, err := parser.ParseFile(fset, path, nil, 0)
			if err != nil {
				return fmt.Errorf("parse: %w", err)
			}
			files = append(files, file)
		}
		lookup := func(path string) (io.ReadCloser, error) {
			if mapped, ok := pkg.ImportMap[path]; ok {
				path = mapped
			}
			export := all[path].Export
			if export == "" {
				return nil, fmt.Errorf("no export data for %s", path)
			}
			return os.Open(export)
		}
		info := &types.Info{Types: map[ast.Expr]types.TypeAndValue{}, Uses: map[*ast.Ident]types.Object{}, Defs: map[*ast.Ident]types.Object{}}
		config := types.Config{Importer: importer.ForCompiler(fset, "gc", lookup)}
		name, _, _ := strings.Cut(id, " ")
		if _, err := config.Check(name, fset, files, info); err != nil {
			return fmt.Errorf("type check %s: %w", id, err)
		}
		checked++
		handles := readHandles(info, files)
		for _, file := range files {
			inspect(info, file, handles, func(pos token.Pos, rule string) {
				at := fset.Position(pos)
				rel, err := filepath.Rel(root, at.Filename)
				if err != nil {
					rel = at.Filename
				}
				findings[fmt.Sprintf("%s\t%d\t%d\t%s", filepath.ToSlash(rel), at.Line, at.Column, rule)] = true
			})
		}
	}
	if checked == 0 {
		return fmt.Errorf("no package was checked")
	}
	lines := make([]string, 0, len(findings))
	for line := range findings {
		lines = append(lines, line)
	}
	sort.Strings(lines)
	for _, line := range lines {
		if _, err := fmt.Println(line); err != nil {
			return fmt.Errorf("write: %w", err)
		}
	}
	return nil
}

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "goignored:", err)
		os.Exit(1)
	}
}
