---
name: golang-practices
description: This document outlines key best practices and conventions for developing in Go, ensuring consistency, readability, and maintainability across projects. Adhering to these guidelines will help agents effectively understand, navigate, and contribute to Go codebases.
---

# Golang Best Practices

NOTE: this skill takes precedence over every other when in conflict.

## 1. Project Structure and Style

- **Package Naming:** All code should reside in appropriately named top-level packages.
- **Binary Locations:** Executable binaries should be placed under `./cmd/<name>/`. These `cmd` directories should contain minimal code, with core logic delegated to top-level "library" packages.
- **REST API:** Always use chi as the router, with middlewares for request logging.
- **Errors:** Always check errors, wrap if needed for clarity.
- **Dev loop:** When writing code, run the golangci linter and the goimports formatter on files you edit.

## 2. Testing Practices

- **Test File Location:** Always create a sibling `_test.go` file within the same package as the code it tests.
- **Golden Files:** For parsing HTTP requests/responses or similar data, use golden files under a `testdata/` directory. These files should be embedded into tests and processed by the code under test.
- **Test Organization:** Tests should be structured with a top-level `TestXXXX` function that orchestrates multiple sub-tests using `t.Run`.
- **Test Naming Convention:** Test names should follow the format: "it should ...".
- **Table-Driven Tests:** Prefer table-driven tests whenever possible for concise and comprehensive test cases.

## 3. Formatting and Linting

- **Formatting:** Code must always be formatted using `goimports -w`.
- **Linting:** `golangci-lint` is the preferred linter for Go projects, ensuring code quality and adherence to best practices.
- **Import order:** first it should be standard library, then 3rd party imports, finally the internal ones.

## 4. Patterns 

### Variable initialization 

When initializing variables, there are two options: 
  - initialize with assignment (myVar := SomeStruct{Field: value})
  - initialize the zero value (myVar := SomeStruct{} or var myVar SomeStruct)

Always prefer to use the `:=` variant unless we are initializing multiple variables at once, in which case a single `var` block is also fine.

### Function signatures 

Use positional arguments as a way of specify required arguments, with a struct as a way of setting optional arguments (the default value should be usable).
However, in the case of the function requiring 4 or more arguments, begin to consider moving them all to a struct, with a `Valid() error` method on it to check for required fields being set as well as valid values for all fields that are passed in.

### Main function 

The main should be a thin wrapper around command-line argument parsing and loading from env vars, passing these as parameters to a `run` function that contains most of the code that would normally go in a `main`. The `run` function should return an error, and the `main` function is basically a wrapper around it that logs the error and calls `os.Exit` with the appropriate code.

Example:
```golang
package main 

import (
  "log/slog"
  "os"
)

func main() {
  // cli arg parsing
  // loading from env vars 
  // some initialization of variables

  code := 0
  if err := run(logger, options); err != nil {
    logger.Error("failed", "err", err)
    code = 1  
  }

  logger.Info("exiting", "code", code)
  os.Exit(code)
}

func run(logger *slog.Logger, options Options) error {
  // initialize some subservices that might need to have their defers run 
  ctx, cancel := context.WithCancel(context.Background())
  defer cancel() 

  store, err := storage.New(ctx, options.StorageBackend, options.StorageCredentialString)
  if err != nil {
    return fmt.Errorf("failed to open storage: %w", err)
  }

  // more code 
  // ...
}
```

### Startup loops with N entities × M stages: parallelize

When the engine (or any service) does an N×M iteration at startup where each cell does a network or DB call (`for _, entity := range entities { for _, stage := range stages { doWork(...) } }`), the loop is a latent outage the moment N grows past a handful — the user base, the asset count, the customer table, etc. The unit tests pass because they run with N=1; the production deployment populates N=232 and the loop never returns, blocking every downstream system that depends on it.

**ALWAYS** convert such loops to `golang.org/x/sync/errgroup` with `SetLimit(workers)`:

```go
g, ctx := errgroup.WithContext(ctx)
g.SetLimit(min(runtime.GOMAXPROCS(0), 8))

for _, entity := range entities {
    entity := entity
    for _, stage := range stages {
        stage := stage
        g.Go(func() error {
            if err := doWork(ctx, entity, stage); err != nil {
                logger.Warn("startup: cell failed",
                    "entity", entity, "stage", stage, "err", err)
                // log-and-continue — one cell must not abort the rest
                return nil
            }
            return nil
        })
    }
}
_ = g.Wait()
```

Rules:

- **SetLimit** so workers never exceed GOMAXPROCS.
- **ctx-aware**: `errgroup.WithContext` cancels siblings when one returns an error; if you log-and-continue, still propagate via the parent ctx so a parent deadline stops the pool.
- **Add a startup deadline** (`context.WithTimeout(parentCtx, 5*time.Minute)`) so an infinite-retry path can't park the process.
- **Log "starting" and "completed"** before/after `g.Wait()` so a missing "completed" log in `kubectl logs` is the first diagnostic.
- **Capture `entity` and `stage` in the goroutine body** (`entity := entity`). Loop variables in Go before 1.22 are shared across iterations.

If you observe "service is up but doing nothing", expose `runtime.NumGoroutine()` on a debug endpoint and a `kubectl exec <pod> -- cat /proc/1/status | grep Threads` check. Expected goroutine count = 1 (main) + N (entity goroutines) + M (lifecycle/watchdog goroutines). Anything less means startup is blocked, not the consumer.

