%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Parser: DataCite (oai_datacite) parsed XML → imo_record.
%%%
%%% Accepts root element: <resource>.
%%% Handles: identifier, alternateIdentifiers, creators, titles,
%%% publisher, publicationYear, dates, resourceType, descriptions.
%%% Also infers schema version from xmlns attribute.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_datacite_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-export([parse/1]).


-spec parse(#xmlElement{}) -> {ok, #imo_record{}} | {error, invalid_metadata}.
parse(#xmlElement{name = resource, content = Content, attributes = Attrs}) ->
    Imo0 = #imo_record{source_schema = datacite},
    Imo1 = lists:foldl(fun process_resource_child/2, Imo0, Content),
    Imo2 = extract_schema_version(Attrs, Imo1),
    {ok, Imo2};
parse(_) ->
    {error, invalid_metadata}.


%%%===================================================================
%%% Top-level children of <resource>
%%%===================================================================

%% @private
-spec process_resource_child(term(), #imo_record{}) -> #imo_record{}.

%% <identifier identifierType="DOI">10.1234/test</identifier>
process_resource_child(#xmlElement{name = identifier, attributes = Attrs, content = TC}, Imo) ->
    Type = get_attr_value(identifierType, Attrs),
    Imo#imo_record{identifiers = Imo#imo_record.identifiers ++ [
        #imo_identifier{value = extract_text(TC), type = Type, is_primary = true}
    ]};

%% <alternateIdentifiers>...</alternateIdentifiers>
process_resource_child(#xmlElement{name = alternateIdentifiers, content = Children}, Imo) ->
    AltIds = lists:foldl(fun
        (#xmlElement{name = alternateIdentifier, attributes = Attrs, content = TC}, Acc) ->
            Type = get_attr_value(alternateIdentifierType, Attrs),
            Acc ++ [#imo_identifier{value = extract_text(TC), type = Type, is_primary = false}];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{identifiers = Imo#imo_record.identifiers ++ AltIds};

%% <creators>...</creators>
process_resource_child(#xmlElement{name = creators, content = Children}, Imo) ->
    Creators = lists:foldl(fun
        (#xmlElement{name = creator, content = CreatorChildren}, Acc) ->
            Acc ++ [parse_creator(CreatorChildren)];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{creators = Imo#imo_record.creators ++ Creators};

%% <titles>...</titles>
%% TODO: titles with titleType="AlternativeTitle" should go to alternative_titles
process_resource_child(#xmlElement{name = titles, content = Children}, Imo) ->
    Titles = lists:foldl(fun
        (#xmlElement{name = title, content = TC}, Acc) ->
            Acc ++ [#imo_title{value = extract_text(TC)}];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{titles = Imo#imo_record.titles ++ Titles};

%% <publisher>Onedata</publisher>
process_resource_child(#xmlElement{name = publisher, content = TC}, Imo) ->
    Imo#imo_record{publishers = Imo#imo_record.publishers ++ [extract_text(TC)]};

%% <publicationYear>2025</publicationYear>
process_resource_child(#xmlElement{name = publicationYear, content = TC}, Imo) ->
    Imo#imo_record{publication_year = extract_text(TC)};

%% <dates>...</dates>
process_resource_child(#xmlElement{name = dates, content = Children}, Imo) ->
    Dates = lists:foldl(fun
        (#xmlElement{name = date, attributes = Attrs, content = TC}, Acc) ->
            DateType = get_attr_value(dateType, Attrs),
            Acc ++ [#imo_date{value = extract_text(TC), date_type = DateType}];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{dates = Imo#imo_record.dates ++ Dates};

%% <resourceType resourceTypeGeneral="Software"/>
%% <resourceType resourceTypeGeneral="Software">Dataset</resourceType>
process_resource_child(#xmlElement{name = resourceType, attributes = Attrs, content = TC}, Imo) ->
    General = get_attr_value(resourceTypeGeneral, Attrs),
    Value = case extract_text(TC) of
        <<>> -> undefined;
        V -> V
    end,
    Imo#imo_record{resource_type = #imo_resource_type{value = Value, general = General}};

%% <descriptions>...</descriptions>
process_resource_child(#xmlElement{name = descriptions, content = Children}, Imo) ->
    Descs = lists:foldl(fun
        (#xmlElement{name = description, attributes = Attrs, content = TC}, Acc) ->
            DescType = get_attr_value(descriptionType, Attrs),
            Acc ++ [#imo_description{value = extract_text(TC), description_type = DescType}];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{descriptions = Imo#imo_record.descriptions ++ Descs};

%% <subjects>...</subjects>
process_resource_child(#xmlElement{name = subjects, content = Children}, Imo) ->
    Subjects = lists:foldl(fun
        (#xmlElement{name = subject, content = TC}, Acc) ->
            case extract_text(TC) of
                <<>> -> Acc;
                V    -> Acc ++ [V]
            end;
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{subjects = Imo#imo_record.subjects ++ Subjects};

%% <contributors>...</contributors>
process_resource_child(#xmlElement{name = contributors, content = Children}, Imo) ->
    Contributors = lists:foldl(fun
        (#xmlElement{name = contributor, content = ContribChildren}, Acc) ->
            Acc ++ [parse_contributor(ContribChildren)];
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{contributors = Imo#imo_record.contributors ++ Contributors};

%% <language>en</language>
process_resource_child(#xmlElement{name = language, content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V    -> Imo#imo_record{languages = Imo#imo_record.languages ++ [V]}
    end;

%% <relatedIdentifiers>...</relatedIdentifiers>
%% IsPartOf relation → is_part_of; all others → relations.
process_resource_child(#xmlElement{name = relatedIdentifiers, content = Children}, Imo) ->
    {IsPartOfs, Relations} = lists:foldl(fun
        (#xmlElement{name = relatedIdentifier, attributes = Attrs, content = TC}, {POAcc, RAcc}) ->
            RelationType = get_attr_value(relationType, Attrs),
            case extract_text(TC) of
                <<>>  -> {POAcc, RAcc};
                Value ->
                    case RelationType of
                        <<"IsPartOf">> -> {POAcc ++ [Value], RAcc};
                        _              -> {POAcc, RAcc ++ [Value]}
                    end
            end;
        (_, Acc) ->
            Acc
    end, {[], []}, Children),
    Imo1 = Imo#imo_record{is_part_of = Imo#imo_record.is_part_of ++ IsPartOfs},
    Imo1#imo_record{relations = Imo1#imo_record.relations ++ Relations};

%% <formats>...</formats>
process_resource_child(#xmlElement{name = formats, content = Children}, Imo) ->
    Formats = lists:foldl(fun
        (#xmlElement{name = format, content = TC}, Acc) ->
            case extract_text(TC) of
                <<>> -> Acc;
                V    -> Acc ++ [V]
            end;
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{formats = Imo#imo_record.formats ++ Formats};

%% <rightsList>...</rightsList>
process_resource_child(#xmlElement{name = rightsList, content = Children}, Imo) ->
    Rights = lists:foldl(fun
        (#xmlElement{name = rights, attributes = Attrs, content = TC}, Acc) ->
            Uri  = get_attr_value(rightsURI, Attrs),
            Text = case extract_text(TC) of <<>> -> undefined; V -> V end,
            case {Uri, Text} of
                {undefined, undefined} -> Acc;
                _                      -> Acc ++ [#imo_rights{uri = Uri, text = Text}]
            end;
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{rights = Imo#imo_record.rights ++ Rights};

%% <geoLocations>...</geoLocations>
%% Only free-text geoLocationPlace is captured; point/box coordinates are omitted.
process_resource_child(#xmlElement{name = geoLocations, content = Children}, Imo) ->
    Places = lists:foldl(fun
        (#xmlElement{name = geoLocation, content = GeoChildren}, Acc) ->
            lists:foldl(fun
                (#xmlElement{name = geoLocationPlace, content = TC}, PAcc) ->
                    case extract_text(TC) of
                        <<>> -> PAcc;
                        V    -> PAcc ++ [V]
                    end;
                (_, PAcc) ->
                    PAcc
            end, Acc, GeoChildren);
        (_, Acc) ->
            Acc
    end, [], Children),
    Imo#imo_record{coverage = Imo#imo_record.coverage ++ Places};

%% Ignore unknown elements and whitespace
process_resource_child(_, Imo) ->
    Imo.


%%%===================================================================
%%% Helpers
%%%===================================================================

%% @private
%% Parses children of a single <creator> element.
-spec parse_creator([term()]) -> #imo_agent{}.
parse_creator(Children) ->
    lists:foldl(fun
        (#xmlElement{name = creatorName, attributes = Attrs, content = TC}, Agent) ->
            NameType = get_attr_value(nameType, Attrs),
            Agent#imo_agent{name = extract_text(TC), name_type = NameType};
        (#xmlElement{name = familyName, content = TC}, Agent) ->
            Agent#imo_agent{family_name = extract_text(TC)};
        (#xmlElement{name = givenName, content = TC}, Agent) ->
            Agent#imo_agent{given_name = extract_text(TC)};
        (#xmlElement{name = affiliation, content = TC}, Agent) ->
            Agent#imo_agent{affiliation = extract_text(TC)};
        (_, Agent) ->
            Agent
    end, #imo_agent{name = <<>>}, Children).

%% @private
%% Parses children of a single <contributor> element (same structure as creator).
-spec parse_contributor([term()]) -> #imo_agent{}.
parse_contributor(Children) ->
    lists:foldl(fun
        (#xmlElement{name = contributorName, attributes = Attrs, content = TC}, Agent) ->
            NameType = get_attr_value(nameType, Attrs),
            Agent#imo_agent{name = extract_text(TC), name_type = NameType};
        (#xmlElement{name = familyName, content = TC}, Agent) ->
            Agent#imo_agent{family_name = extract_text(TC)};
        (#xmlElement{name = givenName, content = TC}, Agent) ->
            Agent#imo_agent{given_name = extract_text(TC)};
        (#xmlElement{name = affiliation, content = TC}, Agent) ->
            Agent#imo_agent{affiliation = extract_text(TC)};
        (_, Agent) ->
            Agent
    end, #imo_agent{name = <<>>}, Children).


%% @private
-spec extract_schema_version([#xmlAttribute{}], #imo_record{}) -> #imo_record{}.
extract_schema_version(Attrs, Imo) ->
    case lists:keyfind(xmlns, #xmlAttribute.name, Attrs) of
        #xmlAttribute{value = "http://datacite.org/schema/kernel-" ++ Version} ->
            Imo#imo_record{schema_version = list_to_binary(Version)};
        _ ->
            Imo
    end.


%% @private
-spec get_attr_value(atom(), [#xmlAttribute{}]) -> undefined | binary().
get_attr_value(Name, Attrs) ->
    case lists:keyfind(Name, #xmlAttribute.name, Attrs) of
        #xmlAttribute{value = Value} -> list_to_binary(Value);
        false -> undefined
    end.


%% @private
-spec extract_text([term()]) -> binary().
extract_text(Content) ->
    list_to_binary(lists:flatten([
        V || #xmlText{value = V} <- Content
    ])).
