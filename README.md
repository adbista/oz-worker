# oz-worker 
 
Note for master's thesis: this repository (branch adbista-branch) contains a prototype of the Integration Model for Onedata (IM4O) focused on machine-actionable dataset publication. Relevant implemented elements include the Intermediate Metadata Object (IMO) representation, generation of JSON-LD manifests, lightweight RO-Crate, IMO entry point. See the implementation files in the `src/` and `include/` directories for concrete mappings.

Developer notes (key files changed in this branch):

- `src/http/gui/page_handlers/page_public_share.erl`: handles the public share landing page and builds the signposting `Link` header; central IM4O entry point for HTML responses.
- `src/http/gui/page_handlers/page_share_manifest_jsonld.erl`: endpoint serving the embedded and detached JSON-LD manifest for a share.
- `src/http/gui/page_handlers/page_share_ro_crate.erl`: endpoint serving the detached RO-Crate (`ro-crate-metadata.json`) export.
- `src/http/gui/page_handlers/page_share_metadata.erl`: generic metadata endpoints for shares (auxiliary representations).
- `src/http/gui/share_landing_page.erl`: HTML landing page template and injection of signposting/manifest snippets.
- `src/http/helpers/handle_signposting.erl`: helpers for building signposting URLs and Link header values.
- `src/http/helpers/share_handle_metadata.erl`: helper utilities for assembling resource-level metadata.
- `src/http/rest/shared_data_redirector.erl`: redirector for serving resource-level representations from Oneproviders (supports pagination/redirect flow).
- `src/http/rest/private_data_redirector.erl`: similar redirector logic for private resource routes.
- `include/metadata/imo.hrl`: definition of the `#imo_record{}` structure (IMO) used as the internal normalized metadata representation.
- `include/datastore/oz_datastore_models.hrl`: datastore fields for cached `manifest_jsonld`, `detached_ro_crate`, and serialized `imo` (persistence layer).
- `src/datastore/models/od_handle.erl`: persistence and retrieval of handle-related metadata including cached IMO/RO-Crate artifacts.
- `src/logic/handles/imo_parser.erl`, `src/logic/handles/imo_parser_helpers.erl`, `src/logic/handles/imo_record_codec.erl`: IMO parsers and codec — parse input schemas (DC/DataCite/EDM/OpenAIRE) into the `IMO` record.
- `src/logic/handles/imo_datacite_parser.erl`, `src/logic/handles/imo_dc_parser.erl`, `src/logic/handles/imo_edm_parser.erl`, `src/logic/handles/imo_openaire_parser.erl`: schema-specific parsers used by the IMO pipeline.
- `src/logic/handles/imo_to_manifest_jsonld.erl`: converter that transforms `IMO` into Schema.org / JSON-LD manifest.
- `src/logic/handles/imo_to_detached_ro_crate.erl`: converter that assembles lightweight detached RO-Crate from `IMO` plus resource-level metadata.
- `src/logic/handles/handle_metadata_cache.erl`: cache layer that serves precomputed `manifest_jsonld` and `detached_ro_crate` to avoid rebuilding on each request.
- `src/logic/handle_logic_plugin.erl`: integration points where IMO pipeline is invoked within handle/share logic.
- `src/graph_sync/provider_gs_translator.erl`: places detached RO-Crate into graph-sync flows (integration with provider sync).

These notes highlight where the IM4O-related functionality lives: parsers/codec build the IMO, converters produce JSON-LD and RO-Crate, persistence lives in `od_handle`, and the page/handler files expose the HTML entry point and machine-readable endpoints.

*oz-worker* is a component of [Onedata](http://onedata.org) distributed data management platform, which serves as a worker process of [Onezone](https://github.com/onedata/onezone) service. Onezone service requires at least one *oz-worker* instance.  Adding more *oz-worker* nodes scales the cluster allowing for processing more requests in parallel. *oz-worker* instances are coordinated by [cluster-manager](https://github.com/onedata/cluster-manager) process, which should be deployed at least in one instance per entire cluster. Adding *cluster-manager* nodes increases fault tolerance of the Onezone service.

*oz-worker* is a specialization of generic Onedata worker process [cluster-worker](https://github.com/onedata/cluster-worker). The *cluster-worker* provides generic funcitonalities such as persistence and cluster management, while *oz-worker* augments it with its specific logic.

The main objective of *oz-worker* is to provide logic for coordinating the *Oneprovider* instances. Onezone acts as an intermediary in a network of cooperating *Oneproviders*. It stores metadata of system entites, i.e. users, groups, spaces and providers, manages relations between them and informs all *oneprovider*s about any changes that are in their region of interest.


# Using

*oz-worker* is an internal component of Onezone service and it should only be started as part of its deployment.

## Dependencies

* docker client > 1.10
* python >= 2.7


## Building
To build *oz-worker* make sure submodules are initialized and use the provided build script:
```
make submodules
./make.py
```

## Configuration and Running
*oz-worker* can be started using [bamboo](https://github.com/onedata/bamboo) scripts that are included in the repository. From the root of *oz-worker* project, run:

```
./bamboos/docker/zone_up.py bamboos/example_env/example_env.json
```

As *oz-worker* won't work without *cluster_manager*, both those applications will be started and connected into a small cluster. The section "zone_domains" in the JSON file defines all instances of onezone clusters that should be started and allows for basic configuration.

After the script has finished, you should have a running, dockerized onezone instance. Enter the graphical user interface on https://<docker-ip>.


# APIs

*oz-worker* has an exhaustive REST API for *Oneprovider*s. Requests are authorized based on *oneprovider* certificates that are sent with every request. The API allows for CRUD operations on users, spaces, groups and providers. The matching client in Erlang is included in *ctool* repository, and is directly used by *oneprovider*s.
