# 🛒 Planogram Scanner

> **Planogram Scanner** — AI-powered sheet parsing for nightfill workers.

Upload weekly **Sales Plan (Planogram)** PDFs, auto-extract the **OGE** and **FGE** sheets as PNG previews, and parse products, reference numbers, aisle locations, and promotional data with **Google Gemini** into a structured, searchable database.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Sheet Types Supported](#sheet-types-supported)
- [Architecture](#architecture)
- [Getting Started](#getting-started)
  - [Prerequisites](#prerequisites)
  - [Installation](#installation)
  - [Configuration](#configuration)
- [Usage](#usage)
- [Project Structure](#project-structure)
- [Technical Details](#technical-details)
  - [AI Parsing Pipeline](#ai-parsing-pipeline)
  - [OGE vs FGE Routing](#oge-vs-fge-routing)
  - [Data Flow](#data-flow)
- [Building & Deployment](#building--deployment)
- [Tech Stack](#tech-stack)

---

## Overview

Planogram Scanner eliminates manual data entry from weekly planogram PDFs. An authenticated admin uploads the full PDF, and the app:

1. Runs **`pdf_scanner.dart`** locally to locate the **OGE** and **FGE** sheets inside the PDF and render them as PNG preview images.
2. Shows the extracted **FGE** and **OGE** PNG images to the admin for verification.
3. Once confirmed, sends the approved PNG images to **Google Gemini** to extract structured product data, ref numbers, dates, and aisle locations.
4. Saves the parsed items to **Supabase** (cloud) with reactive in-memory caching via Riverpod.
5. Surfaces everything in a searchable, filterable interface organised by date, sheet type, and aisle.

---

## Features

| Feature | Description |
|---|---|
| **📄 PDF Sheet Extraction** | Upload the full weekly planogram PDF; `pdf_scanner.dart` locates OGE and FGE sheets and renders PNG previews |
| **👀 Preview & Confirm Step** | Review extracted FGE/OGE PNG images before triggering AI parsing |
| **🤖 Gemini Vision Parsing** | Tap **Scan with Gemini** to parse products, ref numbers, aisles, and promo headers from approved PNGs |
| **🔍 Smart Routing** | Separates OGE (Back Gondola Ends) and FGE (Front Gondola Ends + Entrance) sheets and aisles |
| **📅 Date Extraction** | Automatically extracts "Sales Plan WC" date from sheet headers |
| **🏷️ ADDED/REMOVED Flags** | Detects red/blue status labels critical for Tuesday night changeovers |
| **🗂️ Date-Folder Browsing** | Browse scanned collections grouped by planogram date |
| **🔎 Full-Text Search** | Search across product names, ref numbers, aisle codes, and sheet names |
| **🔐 Admin Auth** | Supabase auth-gated admin workflow; PDF upload and Gemini scanning require admin login |
| **🌐 Cross-Platform** | Runs on web, iOS, and Android — uses `go_router` for clean web URLs |
| **⚡ Local Caching** | Supabase data is cached via Riverpod providers for instant search and browsing |

---

## Sheet Types Supported

### 🔙 OGE (Back Gondola Ends)

Standard grid of 12 boxes: **OGE001** through **OGE012**.

Each box represents one gondola end at the back of the store. Products are arranged in horizontal shelves (top-to-bottom), with optional column splits on a shelf.

### 🔜 FGE (Front Gondola Ends & Entrance)

Two-zone layout divided by a horizontal divider:

| Zone | Sections |
|---|---|
| **Above Divider** (Special Displays) | `BIN` (Front of Store Bin), `ENT001` (Entrance), `POS` (Flexi Stand) |
| **Below Divider** (Numbered FGE Boxes) | `FGE001` – `FGE015` |

FGE sections have varying **layout types**:
- **`standard_shelved`** — Regular horizontal shelves (most FGE boxes)
- **`vertical_bulk`** — Single full-height column, no shelves (e.g., FGE007 "Bulk End")
- **`side_stack`** — Vertical columns alongside shelves

Each FGE section captures:
- Header / promotion type (e.g., "1/2 PRICE", "40% OFF")
- Product names and Ref numbers
- **ADDED** (blue) / **REMOVED** (red) status flags
- Positional data within the layout

---

## Architecture

