## ADDED Requirements

### Requirement: Numbers with a point
The extension SHALL highlight a number with a point as one number, SHALL accept and reject the same forms as the compiler, and SHALL show the type `Fixed` for names whose value is such a number.

#### Scenario: Hover
- **WHEN** the user hovers over `price` in `let price = 12.99`
- **THEN** the hover shows the type `Fixed`

#### Scenario: Too many places
- **WHEN** a document contains `3.14159`
- **THEN** the extension reports the same error as the compiler
