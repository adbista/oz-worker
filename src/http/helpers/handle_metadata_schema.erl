%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Utilities for mapping handle metadata schemas to HTTP-level
%%% representations used by share signposting and metadata endpoints:
%%%   - URL path segment  (/share/:id/metadata/:format)
%%%   - MIME Content-Type
%%%   - Signposting profile URI
%%%   - Format matching (URL name <-> OAI-PMH schema name)
%%%   - Resolving the active metadata format for a share
%%% @end
%%%-------------------------------------------------------------------
-module(handle_metadata_schema).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include_lib("ctool/include/logging.hrl").

-export([
    get_metadata_format/1,
    format_to_path/1,
    schema_to_content_type/1,
    schema_to_profiles/1,
    format_matches_schema/2
]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Returns the URL-friendly metadata format path segment for the
%% share's handle schema, or undefined when the share has no handle.
%% @end
%%--------------------------------------------------------------------
-spec get_metadata_format(ShareData :: map()) -> binary() | undefined.
get_metadata_format(ShareData) ->
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined -> undefined;
        HandleId ->
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    case maps:get(<<"metadataSchema">>, HandleData, undefined) of
                        undefined -> undefined;
                        Schema    -> format_to_path(Schema)
                    end;
                _ ->
                    undefined
            end
    end.

%%--------------------------------------------------------------------
%% @doc
%% Maps OAI-PMH metadata schema identifiers to URL-friendly path
%% segments used in /share/:id/metadata/:format endpoints.
%% Falls back to "dc" for unknown schemas.
%% @end
%%--------------------------------------------------------------------
-spec format_to_path(binary()) -> binary().
format_to_path(<<"oai_dc">>)       -> <<"dc">>;
format_to_path(<<"edm">>)          -> <<"edm">>;
format_to_path(<<"datacite">>)     -> <<"datacite">>;
format_to_path(<<"oai_openaire">>) -> <<"openaire">>;
format_to_path(_)                  -> <<"dc">>.

%%--------------------------------------------------------------------
%% @doc
%% Returns the MIME Content-Type for a metadata schema.
%% EDM (Europeana Data Model) uses RDF/XML; all others use plain XML.
%% Note: no charset suffix — XML defaults to UTF-8 per RFC 7303.
%% @end
%%--------------------------------------------------------------------
-spec schema_to_content_type(binary()) -> binary().
schema_to_content_type(<<"edm">>)      -> <<"application/rdf+xml">>;
schema_to_content_type(<<"datacite">>) -> <<"application/vnd.datacite.datacite+xml">>;
schema_to_content_type(_)              -> <<"application/xml">>.

%%--------------------------------------------------------------------
%% @doc
%% Returns {DirectProfile, OaiProfile} URIs for the "profile" attribute
%% of signposting describedby links.
%% oai_dc has distinct profiles for its two endpoints;
%% all other schemas return the same profile for both.
%% @end
%%--------------------------------------------------------------------
-spec schema_to_profiles(binary()) ->
    {binary() | undefined, binary() | undefined}.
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
%% Returns true when the URL format name matches the handle's OAI-PMH
%% schema, resolving known aliases (dc/oai_dc, datacite/oai_datacite, etc.).
%% @end
%%--------------------------------------------------------------------
-spec format_matches_schema(Format :: binary(), Schema :: binary()) -> boolean().
format_matches_schema(Format, Schema) ->
    case {Format, Schema} of
        {<<"dc">>,       <<"oai_dc">>}       -> true;
        {<<"edm">>,      <<"edm">>}          -> true;
        {<<"datacite">>, <<"datacite">>}     -> true;
        {<<"datacite">>, <<"oai_datacite">>} -> true;
        {<<"openaire">>, <<"oai_openaire">>} -> true;
        {F, F}                               -> true;
        _                                    -> false
    end.
