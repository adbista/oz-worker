%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Compute-and-cache layer for the Schema.org JSON-LD manifest and
%%% detached RO-Crate stored
%%% in each od_handle document.
%%%
%%% The manifest is the pre-rendered JSON binary that gets embedded in
%%% the share landing page as {@lt;script type="application/ld+json"@gt;}.
%%% It is computed from the raw XML metadata through the full pipeline:
%%%
%%%   raw XML -> oai_xml:parse -> imo_parser:parse -> enrich ->
%%%             imo_to_manifest_jsonld:convert -> JSON binary
%%%
%%% Version tags are stored alongside cached outputs:
%%%   - manifest_jsonld_version (imo_to_manifest_jsonld:version/0)
%%%   - detached_ro_crate_version (imo_to_detached_ro_crate:version/0)
%%% On read, if any cached value is missing or stale, all cached outputs
%%% are recomputed and persisted together.
%%%
%%% Entry points:
%%%   generate/1       - (re)computes and persists the manifest; called
%%%                      from handle_logic_plugin on metadata create/update.
%%%   get_or_generate/1 - returns the cached manifest if fresh, otherwise
%%%                       recomputes, persists, and returns; called from
%%%                       page_public_share / page_share_manifest_jsonld on
%%%   get_detached_ro_crate_or_generate/1 - returns detached RO-Crate from
%%%                       cache, recomputing if stale/missing.
%%% @end
%%%-------------------------------------------------------------------
-module(handle_metadata_cache).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include("metadata/imo.hrl").
-include_lib("ctool/include/logging.hrl").

-export([generate/1, get_or_generate/1, get_detached_ro_crate_or_generate/1]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Forces (re)computation of the Schema.org JSON-LD manifest from the
%% raw metadata and persists manifest, detached RO-Crate, and IMO
%% into the document.
%%
%% Called from handle_logic_plugin after metadata create/update.
%% @end
%%--------------------------------------------------------------------
-spec generate(od_handle:id()) -> ok.
generate(HandleId) ->
    try
        case od_handle:get(HandleId) of
            {ok, #document{value = Handle}} ->
                recompute_and_persist(HandleId, Handle),
                ok;
            {error, Reason} ->
                ?warning("handle_metadata_cache:generate(~s) - cannot read handle: ~p", [HandleId, Reason]),
                ok
        end
    catch Class:Reason2:Stacktrace ->
        ?warning("handle_metadata_cache:generate(~s) crashed: ~p:~p~n~p", [HandleId, Class, Reason2, Stacktrace]),
        ok
    end.


%%--------------------------------------------------------------------
%% @doc
%% Returns the cached manifest JSON-LD binary if the stored pipeline
%% version matches the current one. Otherwise recomputes, persists,
%% and returns the fresh manifest.
%%
%% Returns `undefined` when the handle cannot be read at all.
%% @end
%%--------------------------------------------------------------------
-spec get_or_generate(od_handle:id()) -> binary() | undefined.
get_or_generate(HandleId) ->
    case ensure_cached(HandleId) of
        {ok, #od_handle{manifest_jsonld = Cached}} when Cached =/= undefined ->
            Cached;
        {ok, _} ->
            undefined;
        {error, _Reason} ->
            undefined
    end.

%%--------------------------------------------------------------------
%% @doc
%% Returns cached detached RO-Crate JSON-LD binary if fresh; otherwise
%% recomputes, persists, and returns the fresh value.
%% Returns `undefined` when the handle cannot be read.
%% @end
%%--------------------------------------------------------------------
-spec get_detached_ro_crate_or_generate(od_handle:id()) -> binary() | undefined.
get_detached_ro_crate_or_generate(HandleId) ->
    case ensure_cached(HandleId) of
        {ok, #od_handle{detached_ro_crate = Cached}} when Cached =/= undefined ->
            Cached;
        {ok, _} ->
            undefined;
        {error, _Reason} ->
            undefined
    end.


%%%===================================================================
%%% Internal functions
%%%===================================================================

%% @private
-spec ensure_cached(od_handle:id()) -> {ok, od_handle:record()} | {error, term()}.
ensure_cached(HandleId) ->
    case od_handle:get(HandleId) of
        {ok, #document{value = Handle}} ->
            case cache_is_fresh(Handle) of
                true ->
                    {ok, Handle};
                false ->
                    {ok, recompute_and_persist(HandleId, Handle)}
            end;
        {error, _Reason} = Error ->
            Error
    end.


%% @private
-spec cache_is_fresh(od_handle:record()) -> boolean().
cache_is_fresh(#od_handle{
    manifest_jsonld = ManifestJsonLd,
    manifest_jsonld_version = ManifestVersion,
    detached_ro_crate = DetachedRoCrate,
    detached_ro_crate_version = DetachedRoCrateVersion,
    imo = Imo
}) ->
    ManifestJsonLd =/= undefined andalso
    ManifestVersion =:= imo_to_manifest_jsonld:version() andalso
    DetachedRoCrate =/= undefined andalso
    DetachedRoCrateVersion =:= imo_to_detached_ro_crate:version() andalso
    Imo =/= <<>>.

%% @private
%% @doc Recomputes the manifest from the handle's raw metadata,
%% persists the result, and returns the JSON-LD binary.
-spec recompute_and_persist(od_handle:id(), od_handle:record()) -> od_handle:record().
recompute_and_persist(HandleId, Handle) ->
    {ManifestJsonLd, DetachedRoCrate, ImoRecordBin} = compute_cached_metadata(Handle),
    ManifestVersion = imo_to_manifest_jsonld:version(),
    DetachedRoCrateVersion = imo_to_detached_ro_crate:version(),
    {ok, #document{value = UpdatedHandle}} = od_handle:update(HandleId, fun(H) ->
        {ok, H#od_handle{
            manifest_jsonld = ManifestJsonLd,
            manifest_jsonld_version = ManifestVersion,
            detached_ro_crate = DetachedRoCrate,
            detached_ro_crate_version = DetachedRoCrateVersion,
            imo = ImoRecordBin
        }}
    end),
    UpdatedHandle.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Runs the full metadata pipeline on the od_handle record:
%% parse raw XML -> build IMO -> enrich with defaults -> convert to
%% Schema.org JSON-LD and detached RO-Crate maps -> encode as
%% pretty-printed JSON binaries.
%%
%% All URLs (landing page, content-manifest) are resolved at cache-write
%% time using the canonical Onezone domain, so the stored manifest
%% requires no patching at serve time.
%% @end
%%--------------------------------------------------------------------
-spec compute_cached_metadata(od_handle:record()) -> {binary(), binary(), binary()}.
compute_cached_metadata(#od_handle{
    resource_id = ShareId,
    public_handle = PublicHandle,
    metadata = RawMetadata,
    metadata_schema = MetadataSchema,
    creation_time = CreationTime
}) ->
    Imo0 = parse_imo(MetadataSchema, RawMetadata),
    Imo = imo_parser:enrich_with_defaults(Imo0, CreationTime),
    LandingPageUrl = od_share:build_public_url(ShareId),
    ContentManifestJsonLdUrl = handle_signposting:build_content_manifest_jsonld_redirect_url(ShareId),
    %% Detached RO-Crate root @id must point to a downloadable resource —
    %% the share's root file/folder routed through Onezone (file body or
    %% directory TAR), not the share landing page.
    RootContentUrl = handle_signposting:build_root_content_redirect_url(ShareId),
    JsonLdMap = imo_to_manifest_jsonld:convert(Imo, LandingPageUrl, PublicHandle, ContentManifestJsonLdUrl),
    DetachedRoCrateMap = imo_to_detached_ro_crate:convert(Imo, #{root_id => RootContentUrl}),
    ManifestJsonLd = json_utils:encode(JsonLdMap, [pretty]),
    DetachedRoCrate = json_utils:encode(DetachedRoCrateMap, [pretty]),
    ImoRecordBin = imo_record_codec:encode(Imo),
    {ManifestJsonLd, DetachedRoCrate, ImoRecordBin}.


%% @private
-spec parse_imo(od_handle:metadata_schema(), od_handle:raw_metadata()) ->
    #imo_record{}.
parse_imo(MetadataSchema, RawMetadata) ->
    case oai_xml:parse(RawMetadata) of
        {ok, ParsedXml} ->
            case imo_parser:parse(MetadataSchema, ParsedXml) of
                {ok, Imo} ->
                    Imo;
                {error, _Reason} ->
                    #imo_record{source_schema = dc}
            end;
        error ->
            #imo_record{source_schema = dc}
    end.

