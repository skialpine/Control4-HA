# installer-manuals Specification

## Purpose

Installers set up the suite without help. A short Quick Start gets the first
device working, and each driver's guide covers that driver. No document is
longer than an installer will use, and all are built by the driver template.

## Requirements

### Requirement: Every release carries a Quick Start and each driver's guide

Each release SHALL attach the Quick Start PDF and one guide PDF for each driver,
built by the driver template's documentation targets from that release's tagged
sources.

#### Scenario: Publishing a release

- **WHEN** the release workflow publishes a release
- **THEN** it attaches the Quick Start and every driver's guide beside HA
  Extend Connector's package

#### Scenario: The Quick Start is missing

- **WHEN** the Quick Start's source is missing
- **THEN** the build fails, naming it

### Requirement: The Quick Start stays quick

The Quick Start SHALL cover what the installer needs, installing the suite,
connecting it to Home Assistant, adding a first device, the most likely
problems, and where to read next. It SHALL fit on two printed pages.

#### Scenario: Preparing a release that changes setup

- **WHEN** a release changes how the suite is installed, connected or set up
- **THEN** the Quick Start has been followed on a Control4 controller from a
  project with no Home Assistant drivers to a working device

### Requirement: Each guide answers an installer's questions

HA Extend Connector's guide SHALL cover requirements, supported devices,
installation, connection, adding devices, replacing older drivers,
troubleshooting, updates and support. Each other driver's guide SHALL cover what
the driver does, setup, Programming and known limits where there are any, and
what to do when something is wrong.

#### Scenario: Setup stops

- **WHEN** a driver shows a problem in its status
- **THEN** its guide or HA Extend Connector's guide says what to do about it

### Requirement: Installers load one driver

The Quick Start and HA Extend Connector's guide SHALL say, before the
installation steps, that HA Extend Connector is the only driver to load and that
it contains the others. Every other driver's guide SHALL say that the driver
comes with HA Extend Connector and where it is added: with Quick Setup, or for
Media Apps from the Media Player's **Device Setup**.

#### Scenario: Opening a device driver's guide first

- **WHEN** an installer opens a device driver's guide before anything else
- **THEN** its first lines say where the driver is added and that its own file
  is not loaded

### Requirement: Each text has one source

Text that several guides share SHALL be embedded from one file. The README SHALL
be HA Extend Connector's guide followed by the changelog.

#### Scenario: Shared text changes

- **WHEN** a shared documentation source changes
- **THEN** the next build changes every guide that uses it, without a separate
  edit

### Requirement: Documentation fits each edition

Text that differs between the open-source and DriverCentral editions SHALL use
the driver template's build conditions, so each edition's documents show only
its own steps.

#### Scenario: Building the open-source edition

- **WHEN** the open-source documents are built
- **THEN** they describe GitHub releases and no DriverCentral step

### Requirement: The documentation stays public-safe

The documentation SHALL contain no lab, controller or private installation
details.

#### Scenario: Reviewing a documentation change

- **WHEN** a documentation change is audited
- **THEN** the audit confirms that it names no controller, address or lab
  tooling
