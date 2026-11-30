# API Testing Fundamentals

## 1. Introduction

API testing verifies whether an application programming interface behaves according to its functional, technical, and operational requirements.

An API exposes application functionality through defined interfaces. Clients communicate with these interfaces through requests and responses. HTTP-based APIs commonly use methods such as GET, POST, PUT, PATCH, and DELETE.

API testing evaluates the behavior of these interfaces independently and in combination with their underlying application components.

The implementations in this project demonstrate four central areas:

- Unit testing
- Integration testing
- Endpoint testing
- Test structure and execution reporting

The five source files implement these concepts using Python, JavaScript, C++17, Java 17, and PostgreSQL.

## 2. API Testing Architecture

A typical API application contains several interacting layers.

```text
Client
  |
  v
HTTP Endpoint
  |
  v
Controller / Request Handler
  |
  v
Business Service
  |
  v
Repository / Data Access
  |
  v
Database
