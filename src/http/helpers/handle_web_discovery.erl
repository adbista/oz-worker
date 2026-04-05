%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Builds Schema.org JSON-LD metadata for public share landing pages.
%%%
%%% The JSON-LD is embedded in the landing page HTML as a
%%% {@lt;script type="application/ld+json"@gt;} block, making the share
%%% discoverable by search engines (Google Dataset Search, etc.).
%%%
%%% The JSON-LD is pre-computed and cached in od_handle (see handle_manifest_jsonld).
%%% All URLs in the cached manifest use the canonical Onezone domain, so the
%%% document is served as-is without any request-time patching.
%%% @end
%%%-------------------------------------------------------------------
-module(handle_web_discovery).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include_lib("ctool/include/logging.hrl").

-export([build_jsonld/2]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Returns the Schema.org JSON-LD document for a share.
%%
%% Reads the pre-computed manifest from od_handle (recomputing if
%% stale or missing). All URLs in the manifest already use the
%% canonical Onezone domain and require no request-time patching.
%%
%% Returns a pretty-printed JSON binary for embedding in the
%% landing page HTML.
%% @end
%%--------------------------------------------------------------------
-spec build_jsonld(od_share:id(), map()) -> binary().
build_jsonld(_ShareId, ShareData) ->
    HandleId = maps:get(<<"handleId">>, ShareData),
    build_jsonld_from_handle_manifest(HandleId).

%%%===================================================================
%%% Internal functions
%%%===================================================================

%% @private
%% @doc Reads the pre-computed JSON-LD manifest from the od_handle cache
%% (recomputing if stale or missing — see handle_manifest_jsonld).
%% The manifest is returned as-is: it already contains all canonical URLs.
-spec build_jsonld_from_handle_manifest(od_handle:id()) -> binary().
build_jsonld_from_handle_manifest(HandleId) ->
    case handle_manifest_jsonld:get_or_generate(HandleId) of
        undefined -> json_utils:encode(#{}, [pretty]);
        ManifestJsonBin -> ManifestJsonBin
    end.


