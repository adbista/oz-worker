%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Parser: Dublin Core (oai_dc) parsed XML → imo_record.
%%%
%%% Accepts root element: <metadata> or <oai_dc:dc>.
%%% All 15 DC elements are handled. Each can appear 0..N times.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_dc_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-export([parse/1]).


%%--------------------------------------------------------------------
%% @doc
%% Parses a Dublin Core XML element into an #imo_record{}.
%% @end
%%--------------------------------------------------------------------
-spec parse(#xmlElement{}) -> {ok, #imo_record{}} | {error, invalid_metadata}.
parse(#xmlElement{name = Name, content = Content})
        when Name =:= metadata; Name =:= 'oai_dc:dc' ->
    Imo = lists:foldl(fun process_dc_element/2, #imo_record{source_schema = dc}, Content),
    {ok, Imo};
parse(_) ->
    {error, invalid_metadata}.


%%%===================================================================
%%% Internal functions
%%%===================================================================

%% @private
-spec process_dc_element(term(), #imo_record{}) -> #imo_record{}.
process_dc_element(#xmlElement{name = 'dc:identifier', content = TC}, Imo) ->
    Imo#imo_record{identifiers = Imo#imo_record.identifiers ++ [
        #imo_identifier{value = extract_text(TC)}
    ]};

process_dc_element(#xmlElement{name = 'dc:title', content = TC}, Imo) ->
    Imo#imo_record{titles = Imo#imo_record.titles ++ [
        #imo_title{value = extract_text(TC)}
    ]};

process_dc_element(#xmlElement{name = 'dc:creator', content = TC}, Imo) ->
    Imo#imo_record{creators = Imo#imo_record.creators ++ [
        #imo_agent{name = extract_text(TC)}
    ]};

process_dc_element(#xmlElement{name = 'dc:contributor', content = TC}, Imo) ->
    Imo#imo_record{contributors = Imo#imo_record.contributors ++ [
        #imo_agent{name = extract_text(TC)}
    ]};

process_dc_element(#xmlElement{name = 'dc:subject', content = TC}, Imo) ->
    Imo#imo_record{subjects = Imo#imo_record.subjects ++ [extract_text(TC)]};

process_dc_element(#xmlElement{name = 'dc:description', content = TC}, Imo) ->
    Imo#imo_record{descriptions = Imo#imo_record.descriptions ++ [
        #imo_description{value = extract_text(TC)}
    ]};

process_dc_element(#xmlElement{name = 'dc:publisher', content = TC}, Imo) ->
    Imo#imo_record{publishers = Imo#imo_record.publishers ++ [extract_text(TC)]};

process_dc_element(#xmlElement{name = 'dc:date', content = TC}, Imo) ->
    Imo#imo_record{dates = Imo#imo_record.dates ++ [
        #imo_date{value = extract_text(TC)}
    ]};

process_dc_element(#xmlElement{name = 'dc:type', content = TC}, Imo) ->
    Imo#imo_record{resource_type = #imo_resource_type{value = extract_text(TC)}};

process_dc_element(#xmlElement{name = 'dc:format', content = TC}, Imo) ->
    Imo#imo_record{formats = Imo#imo_record.formats ++ [extract_text(TC)]};

process_dc_element(#xmlElement{name = 'dc:source', content = TC}, Imo) ->
    Imo#imo_record{sources = Imo#imo_record.sources ++ [extract_text(TC)]};

process_dc_element(#xmlElement{name = 'dc:language', content = TC}, Imo) ->
    Imo#imo_record{languages = Imo#imo_record.languages ++ [extract_text(TC)]};

process_dc_element(#xmlElement{name = 'dc:relation', content = TC}, Imo) ->
    Imo#imo_record{relations = Imo#imo_record.relations ++ [extract_text(TC)]};

process_dc_element(#xmlElement{name = 'dc:coverage', content = TC}, Imo) ->
    Imo#imo_record{coverage = Imo#imo_record.coverage ++ [extract_text(TC)]};

process_dc_element(#xmlElement{name = 'dc:rights', content = TC}, Imo) ->
    Imo#imo_record{rights = Imo#imo_record.rights ++ [
        #imo_rights{text = extract_text(TC)}
    ]};

%% Ignore whitespace text nodes and unknown elements
process_dc_element(_, Imo) ->
    Imo.


%% @private
-spec extract_text([term()]) -> binary().
extract_text(Content) ->
    list_to_binary(lists:flatten([
        V || #xmlText{value = V} <- Content
    ])).
