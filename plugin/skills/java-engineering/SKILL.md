---
name: java-engineering
description: Implement, debug, review, refactor, and test Java projects using repository-compatible JDK, build tool, framework, concurrency, transaction, and testing practices. Use when affected files include pom.xml or other JVM build files, Java source, JVM configuration, or Java test code.
---

# Java Engineering

Apply Java-specific guidance while preserving the repository's chosen architecture and framework.

## Inspect First

- Read project instructions and identify the JDK/toolchain version, the build setup, modules, how dependencies are declared, static analysis, formatting, and test framework.
- Build the way the repository's own scripts do, with the versions it pins. Do not switch to another build tool version without a reason.
- Activate Spring, Jakarta EE, Quarkus, Micronaut, Android, or other framework guidance only when the project actually uses it.

## Engineering Guidance

- Preserve package and module boundaries; avoid exposing implementation types through public contracts.
- Model nullability and optional values consistently with the existing code. Do not use `Optional` as a universal replacement for nullable fields.
- Keep transaction boundaries at the established service or repository layer and account for proxy-based framework behavior.
- Make thread safety explicit for shared mutable state, executors, futures, reactive streams, and virtual threads.
- Preserve exception semantics and causal chains; do not catch broad exceptions merely to log or return null.
- Match existing serialization, validation, dependency injection, and persistence conventions.
- Reuse JUnit, assertion, mocking, container, and fixture libraries already selected by the repository.

## Verification

Prefer repository scripts and tasks. Start with the affected module and focused test, then broaden to the required build lifecycle checks. Formatting and auto-fix tasks are mutations and require implementation authority.

Do not change the JDK, dependency versions, build plugins, or framework conventions unless the task requires it.
