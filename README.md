# oz-worker 
 
Note for master's thesis: this branch (`adbista-branch`) contains selected
oz-worker changes related to the Integration Model for Onedata (IM4O). It does
not implement the whole conceptual model described in the thesis. The scope in
this repository is the Onezone side of machine-actionable public share
publication: a stable public share landing page, Signposting discovery links,
metadata normalization through an Intermediate Metadata Object (IMO), generated
JSON-LD metadata, a lightweight RO-Crate representation, and Onezone
redirect URLs for resource-level representations served by Oneproviders.

Mapping to the implemented prototype:

- `src/http/gui/page_handlers/page_public_share.erl`: keeps `/share/:share_id`
  as an HTTP 200 landing page for automated clients, adds a `Link:
  rel="linkset"` header, embeds JSON-LD when available, supports `Accept:
  application/ld+json`, and redirects browsers to the GUI share view.
- `src/http/gui/share_landing_page.erl`: injects the linkset tags JSON-LD script, and GUI redirect into the deployed GUI `index.html`.
- `src/http/gui/page_handlers/page_share_manifest_jsonld.erl`,
  `src/http/gui/page_handlers/page_share_ro_crate.erl`, and
  `src/http/gui/page_handlers/page_share_metadata.erl`: expose the generated
  JSON-LD manifest, detached `ro-crate-metadata.json`, and original XML metadata
  for a handle.
- `src/http/helpers/handle_signposting.erl`: builds canonical Onezone URLs for
  the linkset, content manifest, and root shared resource.
- `src/http/rest/shared_data_redirector.erl`: redirects public shared-data
  requests, including representation subpaths and pagination query strings, to
  an available Oneprovider. `src/http/rest/private_data_redirector.erl` contains
  analogous routing logic for private data routes.
- `include/metadata/imo.hrl`, `src/logic/handles/imo_parser*.erl`, and the
  schema-specific parsers in `src/logic/handles/imo_*_parser.erl`: define the
  normalized IMO record and map supported handle metadata schemas into it.
- `src/logic/handles/imo_to_manifest_jsonld.erl` and
  `src/logic/handles/imo_to_detached_ro_crate.erl`: convert the IMO into a
  Schema.org-oriented JSON-LD manifest and a lightweight root-level RO-Crate.
- `src/logic/handles/handle_metadata_cache.erl`,
  `src/datastore/models/od_handle.erl`, and
  `include/datastore/oz_datastore_models.hrl`: store generated outputs,
  converter versions, and the serialized IMO. `src/logic/handle_logic_plugin.erl`
  triggers regeneration after handle metadata creation or update.

The broader thesis model also discusses RO-Crate input materialization, full
resource-level generation in Oneproviders, and versioning of published shares.
Those parts should be treated as conceptual or outside this oz-worker repository
unless they are mapped to the files listed above.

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
