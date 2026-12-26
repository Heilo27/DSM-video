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

func cannotFail(info *types.Info, call *ast.CallExpr) bool {
	sel, ok := ast.Unparen(call.Fun).(*ast.SelectorExpr)
	if !ok {
		return false
	}
	if receiver := info.TypeOf(sel.X); receiver != nil && strings.HasPrefix(receiver.String(), "hash.") {
		return true
	}
	fn, ok := info.Uses[sel.Sel].(*types.Func)
	if !ok {
		return false
	}
	for _, prefix := range []string{"fmt.Print", "fmt.Fprint", "(*bytes.Buffer).Write", "(*strings.Builder).Write"} {
		if strings.HasPrefix(fn.FullName(), prefix) {
			return true
		}
	}
	return false
}

func deferredCleanup(call *ast.CallExpr) bool {
	sel, ok := ast.Unparen(call.Fun).(*ast.SelectorExpr)
	return ok && (sel.Sel.Name == "Close" || sel.Sel.Name == "Rollback")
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

func inspect(info *types.Info, file *ast.File, report func(token.Pos, string)) {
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
			if !deferredCleanup(n.Call) {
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
		for _, file := range files {
			inspect(info, file, func(pos token.Pos, rule string) {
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
