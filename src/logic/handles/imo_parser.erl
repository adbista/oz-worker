%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Dispatcher: routes IMO parsing to the correct schema-specific parser
%%% based on the metadata_schema identifier.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-export([parse/2]).


%%--------------------------------------------------------------------
%% @doc
%% Parses a parsed XML element into an #imo_record{} using the
%% parser matching the given metadata schema.
%% @end
%%--------------------------------------------------------------------
-spec parse(od_handle:metadata_schema(), #xmlElement{}) ->
    {ok, #imo_record{}} | {error, invalid_metadata | unsupported_schema}.
parse(Schema, XmlElement) when Schema =:= <<"oai_dc">>; Schema =:= <<"dc">> ->
    imo_dc_parser:parse(XmlElement);
parse(Schema, XmlElement) when Schema =:= <<"oai_datacite">>; Schema =:= <<"datacite">> ->
    imo_datacite_parser:parse(XmlElement);
parse(Schema, XmlElement) when Schema =:= <<"oai_openaire">>; Schema =:= <<"openaire">> ->
    imo_openaire_parser:parse(XmlElement);
parse(<<"edm">>, XmlElement) ->
    imo_edm_parser:parse(XmlElement);
parse(_, _) ->
    {error, unsupported_schema}.
