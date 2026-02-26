%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Implements FAIR Signposting for Onezone public share landing pages.
%%%
%%% Architecture
%%% ------------
%%%   /share/:id           – HTTP 200 landing page (page_public_share)
%%%                          Link header: rel="linkset" → linkset endpoint
%%%                          HTML body embeds linkset JSON + Schema.org JSON-LD
%%%
%%%   /share/:id/linkset   – HTTP 200 linkset document (page_share_linkset)
%%%                          Content-Type: application/linkset+json (RFC 9264)
%%%                          Contains all signposting relations:
%%%                            cite-as, type, describedby
%%%
%%%   /share/:id/metadata/:fmt – HTTP 200 metadata XML (page_share_metadata)
%%%
%%% RFC 9264 compliance
%%% -------------------
%%%   RFC 9264 defines the application/linkset and application/linkset+json
%%%   media types and the "linkset" link relation type.  It does NOT mandate
%%%   a 3xx redirect on the landing page.  The FAIR Signposting spec requires
%%%   the Link headers to be present on the canonical 200 landing page so that
%%%   automated tools (e.g. F-UJI) can traverse them without following
%%%   redirects.
%%%
%%% Public API
%%% ----------
%%%   Signposting entry points:
%%%     build_landing_link_header/2  – Link header map for the landing page
%%%     build_landing_url/2          – canonical landing page URL
%%%     build_linkset_url/2          – URL of the linkset document
%%%     build_linkset_json/3         – application/linkset+json body
%%%     build_jsonld/3               – Schema.org application/ld+json body
%%%     build_signposting_data/3     – flat [{Rel,Href}|{Rel,Href,Type}] list
%%%
%%%   Metadata format utilities (also used by page_share_metadata):
%%%     metadata_format_to_path/1
%%%     schema_to_content_type/1
%%%     metadata_format_matches_schema/2
%%% @end
%%%-------------------------------------------------------------------
-module(share_signposting_api).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include_lib("ctool/include/logging.hrl").

%% Signposting API
-export([
    build_landing_link_header/2,
    build_landing_url/2,
    build_linkset_url/2,
    build_linkset_json/3,
    build_jsonld/3,
    build_signposting_data/3
]).

%% Metadata format utilities – shared with page_share_metadata
-export([
    metadata_format_to_path/1,
    schema_to_content_type/1,
    metadata_format_matches_schema/2
]).

%%%===================================================================
%%% Signposting API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Builds the HTTP "Link" header map for the landing page.
%% Contains a single link pointing to the linkset document:
%%   <linkset_url>; rel="linkset"; type="application/linkset+json"
%% @end
%%--------------------------------------------------------------------
-spec build_landing_link_header(od_share:id(), cowboy_req:req()) ->
    #{binary() => binary()}.
build_landing_link_header(ShareId, Req) ->
    LinksetUrl = build_linkset_url(ShareId, Req),
    Value = <<"<", LinksetUrl/binary,
              ">; rel=\"linkset\"; type=\"application/linkset+json\"">>,
    #{<<"link">> => Value}.

%%--------------------------------------------------------------------
%% @doc
%% Builds the absolute URL of the canonical landing page.
%% This URL is used as the "anchor" value inside the linkset document.
%% @end
%%--------------------------------------------------------------------
-spec build_landing_url(od_share:id(), cowboy_req:req()) -> binary().
build_landing_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    <<BaseUrl/binary, "/share/", ShareId/binary>>.

%%--------------------------------------------------------------------
%% @doc
%% Builds the absolute URL of the linkset document endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_url(od_share:id(), cowboy_req:req()) -> binary().
build_linkset_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    <<BaseUrl/binary, "/share/", ShareId/binary, "/linkset">>.

%%--------------------------------------------------------------------
%% @doc
%% Builds the RFC 9264 application/linkset+json document body.
%%
%% The document contains a single link context object anchored at the
%% canonical landing page URL, carrying the following relations:
%%   cite-as     – PID/DOI (omitted when the share has no handle)
%%   type        – Schema.org Dataset + AboutPage URIs
%%   describedby – direct XML endpoint + OAI-PMH GetRecord endpoint
%%
%% Returns a compact JSON binary ready to be used as a response body
%% or embedded in HTML inside a <script type="application/linkset+json">.
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_json(od_share:id(), map(), cowboy_req:req()) -> binary().
build_linkset_json(ShareId, ShareData, Req) ->
    LandingUrl = build_landing_url(ShareId, Req),
    SignData   = build_signposting_data(ShareId, ShareData, Req),

    CiteAsLinks = [#{<<"href">> => H, <<"type">> => <<"text/html">>} || {<<"cite-as">>, H} <- SignData],
    TypeLinks   = [#{<<"href">> => H} || {<<"type">>,    H} <- SignData],
    DescByLinks = [
        case T of
            {<<"describedby">>, H, Mime, undefined} ->
                #{<<"href">> => H, <<"type">> => Mime};
            {<<"describedby">>, H, Mime, Profile} ->
                #{<<"href">> => H, <<"type">> => Mime, <<"profile">> => Profile};
            {<<"describedby">>, H, Mime} ->
                #{<<"href">> => H, <<"type">> => Mime};
            {<<"describedby">>, H} ->
                #{<<"href">> => H}
        end
        || T <- SignData, element(1, T) =:= <<"describedby">>
    ],

    %% Build the context object; omit empty relation arrays (RFC 9264 §4.2)
    Ctx0 = #{<<"anchor">> => LandingUrl},
    Ctx1 = case CiteAsLinks of [] -> Ctx0; _ -> Ctx0#{<<"cite-as">>    => CiteAsLinks} end,
    Ctx2 = case TypeLinks   of [] -> Ctx1; _ -> Ctx1#{<<"type">>       => TypeLinks}   end,
    Ctx3 = case DescByLinks of [] -> Ctx2; _ -> Ctx2#{<<"describedby">> => DescByLinks} end,

    json_utils:encode(#{<<"linkset">> => [Ctx3]}).

%%--------------------------------------------------------------------
%% @doc
%% Builds the Schema.org application/ld+json script content.
%%
%% Produces a Dataset / AboutPage JSON-LD document anchored at the
%% canonical landing page URL.  When a PID/DOI is available it is used
%% as @id and also exposed as the "identifier" property.
%%
%% Returns a pretty-printed JSON binary suitable for embedding inside
%% <script type="application/ld+json"> in the landing page HTML.
%% @end
%%--------------------------------------------------------------------
-spec build_jsonld(od_share:id(), map(), cowboy_req:req()) -> binary().
build_jsonld(ShareId, ShareData, Req) ->
    LandingUrl  = build_landing_url(ShareId, Req),
    Name        = maps:get(<<"name">>,        ShareData, <<"">>),
    Description = maps:get(<<"description">>, ShareData, <<"">>),

    CiteAs = case build_cite_as_data(ShareData) of
        [{<<"cite-as">>, Pid}] -> Pid;
        []                     -> undefined
    end,

    %% Prefer DOI as canonical @id; fall back to landing URL
    Id = case CiteAs of
        undefined -> LandingUrl;
        _         -> CiteAs
    end,

    Base = #{
        <<"@context">> => <<"https://schema.org/">>,
        <<"@type">>    => [<<"Dataset">>, <<"AboutPage">>],
        <<"@id">>      => Id,
        <<"url">>      => LandingUrl,
        <<"name">>     => Name
    },

    M1 = case Description of
        <<"">> -> Base;
        D      -> Base#{<<"description">> => D}
    end,
    M2 = case CiteAs of
        undefined -> M1;
        Pid2      -> M1#{<<"identifier">> => Pid2}
    end,

    json_utils:encode(M2, [pretty]).

%%--------------------------------------------------------------------
%% @doc
%% Builds structured signposting data as a flat list of link tuples.
%% Each element is {Rel, Href} or {Rel, Href, Type}.
%% Used internally by build_linkset_json/3 and available for reuse.
%% @end
%%--------------------------------------------------------------------
-spec build_signposting_data(od_share:id(), map(), cowboy_req:req()) ->
    [{binary(), binary()} | {binary(), binary(), binary()} |
     {binary(), binary(), binary(), binary() | undefined}].
build_signposting_data(ShareId, ShareData, Req) ->
    lists:flatten([
        build_cite_as_data(ShareData),
        build_type_data(),
        build_describedby_data(ShareId, ShareData, Req)
    ]).

%%%===================================================================
%%% Metadata format utilities (shared with page_share_metadata)
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Maps OAI-PMH metadata schema identifiers to URL-friendly path
%% segments used in /share/:id/metadata/:format endpoints.
%% Falls back to "datacite" for unknown schemas.
%% @end
%%--------------------------------------------------------------------
-spec metadata_format_to_path(binary()) -> binary().
metadata_format_to_path(<<"oai_dc">>)       -> <<"dc">>;
metadata_format_to_path(<<"edm">>)          -> <<"edm">>;
metadata_format_to_path(<<"oai_datacite">>) -> <<"datacite">>;
metadata_format_to_path(<<"datacite">>)     -> <<"datacite">>;
metadata_format_to_path(<<"oai_openaire">>) -> <<"openaire">>;
metadata_format_to_path(_)                  -> <<"datacite">>. %% default fallback

%%--------------------------------------------------------------------
%% @doc
%% Returns the MIME Content-Type for a metadata schema.
%% EDM (Europeana Data Model) uses RDF/XML; all others use plain XML.
%% Note: no charset suffix — XML defaults to UTF-8 per RFC 7303.
%% @end
%%--------------------------------------------------------------------
-spec schema_to_content_type(binary()) -> binary().
schema_to_content_type(<<"edm">>) -> <<"application/rdf+xml">>;
schema_to_content_type(_)         -> <<"application/xml">>.

%%--------------------------------------------------------------------
%% @doc
%% Returns {DirectProfile, OaiProfile} profile URIs for a metadata schema.
%% Used to populate the "profile" attribute of describedby links in the
%% RFC 9264 linkset document.
%%
%% For oai_dc the direct endpoint follows the plain DC namespace, while the
%% OAI-PMH endpoint wraps it in the OAI-DC envelope — hence different profiles.
%% All other schemas share the same profile for both endpoints.
%% @end
%%--------------------------------------------------------------------
-spec schema_to_profiles(binary()) -> {binary() | undefined, binary() | undefined}.
schema_to_profiles(<<"oai_dc">>) ->
    {<<"http://purl.org/dc/elements/1.1/">>,
     <<"http://www.openarchives.org/OAI/2.0/oai_dc/">>};
schema_to_profiles(<<"oai_datacite">>) ->
    P = <<"http://datacite.org/schema/kernel-4">>,
    {P, P};
schema_to_profiles(<<"datacite">>) ->
    P = <<"http://datacite.org/schema/kernel-4">>,
    {P, P};
schema_to_profiles(<<"oai_openaire">>) ->
    P = <<"http://namespace.openaire.eu/schema/oaire/">>,
    {P, P};
schema_to_profiles(<<"edm">>) ->
    P = <<"http://www.europeana.eu/schemas/edm/">>,
    {P, P};
schema_to_profiles(_) ->
    {undefined, undefined}.

%%--------------------------------------------------------------------
%% @doc
%% Returns true when the URL-facing format name matches the handle's
%% OAI-PMH metadata schema identifier, handling known aliases.
%%
%% Known alias pairs:
%%   dc       ↔ oai_dc
%%   datacite ↔ datacite or oai_datacite
%%   openaire ↔ oai_openaire
%%   edm      ↔ edm
%% @end
%%--------------------------------------------------------------------
-spec metadata_format_matches_schema(binary(), binary()) -> boolean().
metadata_format_matches_schema(RequestedFormat, MetadataSchema) ->
    case {RequestedFormat, MetadataSchema} of
        {<<"dc">>,       <<"oai_dc">>}       -> true;
        {<<"edm">>,      <<"edm">>}          -> true;
        {<<"datacite">>, <<"datacite">>}     -> true;
        {<<"datacite">>, <<"oai_datacite">>} -> true;
        {<<"openaire">>, <<"oai_openaire">>} -> true;
        {Format,         Format}             -> true;  %% exact match fallback
        _                                    -> false
    end.

%%%===================================================================
%%% Internal link builders
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds cite-as link data pointing to the persistent identifier (DOI/PID).
%% Returns [] when the share has no handle or no public handle URL.
%% @end
%%--------------------------------------------------------------------
-spec build_cite_as_data(map()) -> [{binary(), binary()}].
build_cite_as_data(ShareData) ->
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            [];
        HandleId ->
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    case maps:get(<<"publicHandle">>, HandleData, undefined) of
                        undefined    -> [];
                        PublicHandle -> [{<<"cite-as">>, PublicHandle}]
                    end;
                _ ->
                    []
            end
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds type link data using Schema.org URIs.
%% Dual-typing strategy:
%%   Dataset   – describes the content nature of the resource
%%   AboutPage – describes the landing page nature of the resource
%% @end
%%--------------------------------------------------------------------
-spec build_type_data() -> [{binary(), binary()}].
build_type_data() ->
    [
        {<<"type">>, <<"https://schema.org/Dataset">>},
        {<<"type">>, <<"https://schema.org/AboutPage">>}
    ].

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby link data pointing to metadata document endpoints.
%%
%% When the share has an associated handle, two endpoints are produced
%% in the handle's metadata schema:
%%   - direct XML endpoint:  /share/:id/metadata/:format
%%   - OAI-PMH GetRecord:    /oai_pmh?verb=GetRecord&...
%%
%% When there is no handle, falls back to the DataCite direct endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_describedby_data(od_share:id(), map(), cowboy_req:req()) ->
    [{binary(), binary(), binary()}].
build_describedby_data(ShareId, ShareData, Req) ->
    BaseUrl = build_base_url(Req),
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            %% No handle – fall back to DataCite direct endpoint
            P   = <<"http://datacite.org/schema/kernel-4">>,
            Url = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/datacite">>,
            [{<<"describedby">>, Url, <<"application/xml">>, P}];
        HandleId ->
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    Schema = maps:get(<<"metadataSchema">>, HandleData, <<"oai_dc">>),
                    build_describedby_for_schema(
                        BaseUrl, ShareId, HandleId, cowboy_req:host(Req), Schema
                    );
                _ ->
                    P   = <<"http://datacite.org/schema/kernel-4">>,
                    Url = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/datacite">>,
                    [{<<"describedby">>, Url, <<"application/xml">>, P}]
            end
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby entries for a specific metadata schema.
%% Produces both the direct /share/:id/metadata/:format endpoint and
%% the OAI-PMH GetRecord endpoint for the same format.
%% @end
%%--------------------------------------------------------------------
-spec build_describedby_for_schema(
    BaseUrl  :: binary(),
    ShareId  :: od_share:id(),
    HandleId :: od_handle:id(),
    Host     :: binary(),
    Schema   :: binary()
) -> [{binary(), binary(), binary()}].
build_describedby_for_schema(BaseUrl, ShareId, HandleId, Host, Schema) ->
    Path                        = metadata_format_to_path(Schema),
    MimeType                    = schema_to_content_type(Schema),
    {DirectProfile, _OaiProfile} = schema_to_profiles(Schema),
    OaiId     = <<"oai:", Host/binary, ":", HandleId/binary>>,
    OaiEnc    = http_utils:url_encode(OaiId),
    OaiUrl    = <<BaseUrl/binary, "/oai_pmh?verb=GetRecord&identifier=",
                  OaiEnc/binary, "&metadataPrefix=", Schema/binary>>,
    DirectUrl = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/", Path/binary>>,
    [
        {<<"describedby">>, DirectUrl, MimeType, DirectProfile},
        {<<"describedby">>, OaiUrl,    <<"text/xml">>, undefined}
    ].

%%%===================================================================
%%% Internal helpers
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Derives the origin URL (scheme://host[:port]) from the Cowboy request.
%% Standard ports (443 for HTTPS, 80 for HTTP) are omitted.
%% @end
%%--------------------------------------------------------------------
-spec build_base_url(cowboy_req:req()) -> binary().
build_base_url(Req) ->
    Scheme = cowboy_req:scheme(Req),
    Host   = cowboy_req:host(Req),
    Port   = cowboy_req:port(Req),
    case {Scheme, Port} of
        {<<"https">>, 443} -> <<"https://", Host/binary>>;
        {<<"http">>,   80} -> <<"http://",  Host/binary>>;
        _ ->
            PortBin = integer_to_binary(Port),
            <<Scheme/binary, "://", Host/binary, ":", PortBin/binary>>
    end.
